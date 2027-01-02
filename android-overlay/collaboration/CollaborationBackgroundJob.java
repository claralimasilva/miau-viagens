package br.com.miau.viagens;

import android.app.job.JobParameters;
import android.app.job.JobService;
import android.os.Handler;
import android.os.Looper;
import io.flutter.FlutterInjector;
import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.embedding.engine.dart.DartExecutor;
import io.flutter.embedding.engine.loader.FlutterLoader;
import io.flutter.plugin.common.MethodChannel;

/** One background run at a time, on the existing foreground engine if alive.
 * A new UI engine waits for the headless job to close its database and finish
 * any in-flight session rotation. All coordinator state lives on the service
 * main thread; callbacks for obsolete runs are ignored. */
public final class CollaborationBackgroundJob extends JobService {
    private static final Handler MAIN = new Handler(Looper.getMainLooper());
    private static final long WATCHDOG = 4L * 60L * 1000L;
    private static Run active;

    private static final class Run {
        final CollaborationBackgroundJob service;
        final JobParameters params;
        final CollaborationBackgroundBridge host;
        FlutterEngine engine;
        CollaborationCipherBridge cipher;
        MethodChannel channel;
        Runnable watchdog;
        boolean stopped;
        boolean yielded;
        boolean completed;
        Run(CollaborationBackgroundJob service, JobParameters params, CollaborationBackgroundBridge host) {
            this.service = service;
            this.params = params;
            this.host = host;
        }
    }

    static boolean isRunning() { return active != null; }
    static boolean headlessRunning() { return active != null && active.host == null; }
    static boolean runningIn(CollaborationBackgroundBridge bridge) {
        return active != null && active.host == bridge && canContinue(active);
    }
    static void foregroundArrived() {
        if (headlessRunning()) active.yielded = true;
    }
    static void foregroundDestroyed(CollaborationBackgroundBridge bridge) {
        if (active != null && active.host == bridge) {
            // The activity's Dart engine is about to close. A stopped run
            // cannot later clear a draft or display a notification.
            active.yielded = true;
            finish(active, true);
        }
    }
    static void cancel() {
        if (active != null) active.yielded = true;
    }
    private static boolean canContinue(Run run) {
        return active == run && !run.completed && !run.stopped && !run.yielded &&
            CollaborationBackgroundBridge.enabled(run.service);
    }

    @Override public boolean onStartJob(JobParameters params) {
        if (!CollaborationBackgroundBridge.enabled(this) ||
                params.getExtras().getLong("version", -1L) != CollaborationBackgroundBridge.appVersion(this))
            return false;
        if (active != null) return false;
        final CollaborationBackgroundBridge host = CollaborationBackgroundBridge.foreground;
        if (host != null && !host.ready) return false;

        final Run run = new Run(this, params, host);
        active = run;
        // Never tear down another run's engine or block the main thread.
        run.watchdog = () -> {
            if (active == run) {
                run.yielded = true;
                finish(run, true);
            }
        };
        MAIN.postDelayed(run.watchdog, WATCHDOG);
        if (host != null) {
            host.channel.invokeMethod("run", null, new MethodChannel.Result() {
                @Override public void success(Object result) { finish(run, Boolean.TRUE.equals(result)); }
                @Override public void error(String code, String message, Object details) { finish(run, true); }
                @Override public void notImplemented() { finish(run, true); }
            });
        } else {
            MAIN.post(() -> startHeadless(run));
        }
        return true;
    }

    private static void startHeadless(Run run) {
        if (!canContinue(run)) { finish(run, true); return; }
        try {
            final FlutterLoader loader = FlutterInjector.instance().flutterLoader();
            loader.startInitialization(run.service.getApplicationContext());
            loader.ensureInitializationCompleteAsync(run.service.getApplicationContext(), null, MAIN,
                () -> startHeadlessEngine(run, loader));
        } catch (RuntimeException | LinkageError failure) {
            finish(run, true);
        }
    }

    private static void startHeadlessEngine(Run run, FlutterLoader loader) {
        if (!canContinue(run)) { finish(run, true); return; }
        try {
            final FlutterEngine engine = new FlutterEngine(run.service.getApplicationContext());
            run.engine = engine;
            run.cipher = new CollaborationCipherBridge(run.service.getApplicationContext(),
                engine.getDartExecutor().getBinaryMessenger());
            run.channel = new MethodChannel(engine.getDartExecutor().getBinaryMessenger(),
                CollaborationBackgroundBridge.CHANNEL);
            run.channel.setMethodCallHandler((call, result) -> {
                switch (call.method) {
                    case "schedule":
                        if (Boolean.FALSE.equals(call.arguments)) {
                            result.success(CollaborationBackgroundBridge.schedule(run.service, false));
                        } else {
                            result.error("background", "Agendamento não permitido.", null);
                        }
                        break;
                    case "pushEnabled":
                        if (canContinue(run)) CollaborationBackgroundBridge.setPushEnabled(
                            run.service, Boolean.TRUE.equals(call.arguments), result);
                        else result.success(false);
                        break;
                    case "pushToken":
                        if (canContinue(run)) CollaborationBackgroundBridge.pushToken(run.service, result);
                        else result.success(null);
                        break;
                    case "shouldContinue":
                        result.success(canContinue(run));
                        break;
                    case "notify":
                        if (canContinue(run)) CollaborationBackgroundBridge.notifyChange(run.service);
                        result.success(null);
                        break;
                    case "finish":
                        result.success(null);
                        MAIN.post(() -> finish(run, Boolean.TRUE.equals(call.arguments)));
                        break;
                    default:
                        result.notImplemented();
                }
            });
            engine.getDartExecutor().executeDartEntrypoint(
                new DartExecutor.DartEntrypoint(loader.findAppBundlePath(), "collaborationBackgroundMain"));
        } catch (RuntimeException | LinkageError failure) {
            finish(run, true);
        }
    }

    private static void finish(Run run, boolean retry) {
        if (active != run || run.completed) return;
        run.completed = true;
        MAIN.removeCallbacks(run.watchdog);
        // Native encryption executor shuts down only for this engine.
        if (run.channel != null) run.channel.setMethodCallHandler(null);
        if (run.cipher != null) run.cipher.destroy();
        if (run.engine != null) run.engine.destroy();
        active = null;
        if (!run.stopped) {
            run.service.jobFinished(run.params,
                retry && CollaborationBackgroundBridge.enabled(run.service));
        }
        CollaborationBackgroundBridge.headlessFinished();
    }

    @Override public boolean onStopJob(JobParameters params) {
        final Run run = active;
        if (run != null && run.service == this && run.params.getJobId() == params.getJobId()) {
            run.stopped = true;
            run.yielded = true;
            // Do not destroy a headless engine mid SQLite transaction or
            // during secure-storage refresh; its cooperative stop checks
            // will close the db, and watchdog handles a hung isolate.
        }
        return CollaborationBackgroundBridge.enabled(this);
    }
}

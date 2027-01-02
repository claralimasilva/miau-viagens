package br.com.miau.viagens;

import android.Manifest;
import android.app.Activity;
import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.job.JobInfo;
import android.app.job.JobScheduler;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.PackageManager;
import android.os.Build;
import android.os.PersistableBundle;
import com.google.firebase.messaging.FirebaseMessaging;
import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodChannel;

/**
 * Main-thread coordinator for the single foreground or headless Flutter
 * engine. No tokens, group contents or participant identities are stored
 * by this bridge. The Dart secure-storage session remains the authority.
 */
public final class CollaborationBackgroundBridge {
    static final String CHANNEL = "br.com.miau.viagens/collaboration-background";
    static final int PERIODIC_JOB = 73490;
    static final int IMMEDIATE_JOB = 73491;
    static final int PUSH_JOB = 73493;
    private static final int NOTIFICATION = 73492;
    private static final int NOTIFICATION_PERMISSION = 7349;
    private static final String NOTIFICATION_CHANNEL = "miau_viagens_colaboracao";
    static final long PERIOD = 15L * 60L * 1000L;
    static CollaborationBackgroundBridge foreground;
    final Activity activity;
    final MethodChannel channel;
    boolean ready;
    MethodChannel.Result awaiting;
    MethodChannel.Result permissionPending;

    public CollaborationBackgroundBridge(Activity activity, BinaryMessenger messenger) {
        this.activity = activity;
        channel = new MethodChannel(messenger, CHANNEL);
        foreground = this;
        // This must happen before the Flutter database bootstrap can run.
        CollaborationBackgroundJob.foregroundArrived();
        channel.setMethodCallHandler((call, result) -> {
            try {
                switch (call.method) {
                    case "awaitForeground":
                        if (CollaborationBackgroundJob.headlessRunning()) {
                            if (awaiting != null) {
                                result.error("busy", "Inicialização em andamento.", null);
                            } else {
                                awaiting = result;
                            }
                        } else {
                            result.success(null);
                        }
                        break;
                    case "ready":
                        ready = true;
                        result.success(null);
                        break;
                    case "schedule":
                        result.success(schedule(activity, Boolean.TRUE.equals(call.arguments)));
                        break;
                    case "pushEnabled":
                        setPushEnabled(activity, Boolean.TRUE.equals(call.arguments), result);
                        break;
                    case "pushToken":
                        pushToken(activity, result);
                        break;
                    case "kick":
                        kick(activity);
                        result.success(null);
                        break;
                    case "shouldContinue":
                        result.success(CollaborationBackgroundJob.runningIn(this));
                        break;
                    case "notify":
                        if (CollaborationBackgroundJob.runningIn(this)) notifyChange(activity);
                        result.success(null);
                        break;
                    case "permission":
                        requestNotificationPermission(result);
                        break;
                    case "cancelNotification":
                        cancelNotification(activity);
                        result.success(null);
                        break;
                    default:
                        result.notImplemented();
                }
            } catch (RuntimeException failure) {
                result.error("background", "Sincronização indisponível.", null);
            }
        });
    }

    static void headlessFinished() {
        final CollaborationBackgroundBridge host = foreground;
        if (host != null && host.awaiting != null) {
            final MethodChannel.Result result = host.awaiting;
            host.awaiting = null;
            result.success(null);
        }
    }

    public void destroy() {
        if (foreground == this) foreground = null;
        ready = false;
        awaiting = null;
        if (permissionPending != null) {
            permissionPending.success(false);
            permissionPending = null;
        }
        channel.setMethodCallHandler(null);
        CollaborationBackgroundJob.foregroundDestroyed(this);
    }

    private static SharedPreferences prefs(Context context) {
        return context.getSharedPreferences("miau_collaboration_scheduler", Context.MODE_PRIVATE);
    }

    static long appVersion(Context context) {
        try {
            final android.content.pm.PackageInfo info = context.getPackageManager()
                .getPackageInfo(context.getPackageName(), 0);
            return Build.VERSION.SDK_INT >= 28 ? info.getLongVersionCode() : info.versionCode;
        } catch (PackageManager.NameNotFoundException e) {
            return -1L;
        }
    }

    static boolean enabled(Context context) {
        // A restored job from a previous app version must not open an old
        // SQLite schema. The foreground migration re-enables it afterwards.
        return prefs(context).getBoolean("enabled", false) &&
            prefs(context).getLong("version", -1L) == appVersion(context) &&
            appVersion(context) >= 0L;
    }

    static boolean schedule(Context context, boolean enabled) {
        final JobScheduler scheduler = context.getSystemService(JobScheduler.class);
        if (!enabled) {
            disablePush(context);
            prefs(context).edit().clear().commit();
            if (scheduler != null) {
                scheduler.cancel(PERIODIC_JOB);
                scheduler.cancel(IMMEDIATE_JOB);
                scheduler.cancel(PUSH_JOB);
            }
            CollaborationBackgroundJob.cancel();
            cancelNotification(context);
            return true;
        }
        if (scheduler == null) return false;
        final long version = appVersion(context);
        if (version < 0L) return false;
        if (!prefs(context).edit().putBoolean("enabled", true).putLong("version", version).commit())
            return false;
        // Don't replace a live periodic job (repeated widget rebuilds and
        // account restoration must not reset the 15-minute interval).
        final JobInfo existing = scheduler.getPendingJob(PERIODIC_JOB);
        if (existing != null && existing.getExtras().getLong("version", -1L) == version) return true;
        final PersistableBundle extras = new PersistableBundle();
        extras.putLong("version", version);
        final JobInfo job = new JobInfo.Builder(PERIODIC_JOB,
                new ComponentName(context, CollaborationBackgroundJob.class))
            .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
            .setPeriodic(PERIOD)
            .setPersisted(true)
            .setExtras(extras)
            .build();
        return scheduler.schedule(job) == JobScheduler.RESULT_SUCCESS;
    }

    static void kick(Context context) {
        if (!enabled(context)) return;
        final JobScheduler scheduler = context.getSystemService(JobScheduler.class);
        if (scheduler == null || scheduler.getPendingJob(IMMEDIATE_JOB) != null ||
                CollaborationBackgroundJob.isRunning()) return;
        final PersistableBundle extras = new PersistableBundle();
        extras.putLong("version", appVersion(context));
        scheduler.schedule(new JobInfo.Builder(IMMEDIATE_JOB,
                new ComponentName(context, CollaborationBackgroundJob.class))
            .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
            .setMinimumLatency(0L)
            .setPersisted(true)
            .setExtras(extras)
            .build());
    }

    static boolean pushAllowed(Context context) {
        if (!enabled(context) || !prefs(context).getBoolean("push", false)) return false;
        final NotificationManager manager = notificationManager(context);
        if (manager == null || (Build.VERSION.SDK_INT >= 24 && !manager.areNotificationsEnabled())) return false;
        if (Build.VERSION.SDK_INT >= 26) {
            final NotificationChannel channel = manager.getNotificationChannel(NOTIFICATION_CHANNEL);
            if (channel == null || channel.getImportance() == NotificationManager.IMPORTANCE_NONE) return false;
        }
        return Build.VERSION.SDK_INT < 33 || context.checkSelfPermission(
            Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED;
    }

    private static com.google.android.gms.tasks.Task<Void> deleting;
    static void disablePush(Context context) {
        final boolean wasEnabled = prefs(context).getBoolean("push", false);
        prefs(context).edit().remove("push").commit();
        if (wasEnabled) deletePushToken();
    }

    private static void deletePushToken() {
        try {
            if (deleting == null || deleting.isComplete())
                deleting = FirebaseMessaging.getInstance().deleteToken();
        } catch (RuntimeException | LinkageError ignored) { /* periodic fallback */ }
    }

    static void setPushEnabled(Context context, boolean requested, MethodChannel.Result result) {
        if (!requested) {
            disablePush(context);
            result.success(false);
            return;
        }
        if (!enabled(context) || !prefs(context).edit().putBoolean("push", true).commit()
                || !pushAllowed(context)) {
            disablePush(context);
            result.success(false);
            return;
        }
        result.success(true);
    }

    static void pushToken(Context context, MethodChannel.Result result) {
        if (!pushAllowed(context)) { result.success(null); return; }
        try {
            if (deleting != null && !deleting.isComplete()) {
                deleting.addOnCompleteListener(task -> pushToken(context, result));
                return;
            }
            FirebaseMessaging.getInstance().getToken().addOnCompleteListener(task -> {
                if (task.isSuccessful() && pushAllowed(context)) result.success(task.getResult());
                else result.success(null);
            });
        } catch (RuntimeException | LinkageError failure) {
            result.success(null);
        }
    }

    static void kickPush(Context context, boolean highPriority) {
        if (!pushAllowed(context)) return;
        final JobScheduler scheduler = context.getSystemService(JobScheduler.class);
        if (scheduler == null || CollaborationBackgroundJob.isRunning()
                || scheduler.getPendingJob(PUSH_JOB) != null) return;
        if (Build.VERSION.SDK_INT >= 31 && highPriority) {
            try {
                final PersistableBundle extras = new PersistableBundle();
                extras.putLong("version", appVersion(context));
                final JobInfo job = new JobInfo.Builder(PUSH_JOB,
                    new ComponentName(context, CollaborationBackgroundJob.class))
                    .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                    .setExpedited(true).setExtras(extras).build();
                if (scheduler.schedule(job) == JobScheduler.RESULT_SUCCESS) return;
            } catch (RuntimeException ignored) { /* quota or unsupported expedited work */ }
        }
        kick(context);
    }

    private static NotificationManager notificationManager(Context context) {
        final NotificationManager manager = context.getSystemService(NotificationManager.class);
        if (manager != null && Build.VERSION.SDK_INT >= 26) {
            final NotificationChannel channel = new NotificationChannel(
                NOTIFICATION_CHANNEL,
                "Viagens compartilhadas",
                NotificationManager.IMPORTANCE_DEFAULT);
            channel.setDescription("Novas alterações de outros participantes");
            channel.setLockscreenVisibility(Notification.VISIBILITY_PRIVATE);
            manager.createNotificationChannel(channel);
        }
        return manager;
    }

    private void requestNotificationPermission(MethodChannel.Result result) {
        final NotificationManager manager = notificationManager(activity);
        if (manager == null) { result.success(false); return; }
        if (Build.VERSION.SDK_INT >= 33 &&
                activity.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
            if (permissionPending != null) { result.success(false); return; }
            // Only called from an explicit in-app action. Resolve when the
            // user actually answers, not immediately after opening the prompt.
            permissionPending = result;
            try {
                activity.requestPermissions(new String[]{Manifest.permission.POST_NOTIFICATIONS}, NOTIFICATION_PERMISSION);
            } catch (RuntimeException failure) {
                permissionPending = null;
                result.success(false);
            }
            return;
        }
        result.success(Build.VERSION.SDK_INT < 24 || manager.areNotificationsEnabled());
    }

    public boolean permissionResult(int requestCode) {
        if (requestCode != NOTIFICATION_PERMISSION) return false;
        final MethodChannel.Result pending = permissionPending;
        permissionPending = null;
        if (pending != null) {
            final NotificationManager manager = notificationManager(activity);
            pending.success(activity.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS)
                == PackageManager.PERMISSION_GRANTED && manager != null && manager.areNotificationsEnabled());
        }
        return true;
    }

    static void notifyChange(Context context) {
        if (!enabled(context)) return;
        final NotificationManager manager = notificationManager(context);
        if (manager == null || (Build.VERSION.SDK_INT >= 24 && !manager.areNotificationsEnabled())) return;
        if (Build.VERSION.SDK_INT >= 33 &&
                context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED)
            return;
        final Intent open = context.getPackageManager().getLaunchIntentForPackage(context.getPackageName());
        if (open == null) return;
        open.addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP | Intent.FLAG_ACTIVITY_SINGLE_TOP);
        final PendingIntent tap = PendingIntent.getActivity(
            context, NOTIFICATION, open, PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);
        final Notification.Builder builder = Build.VERSION.SDK_INT >= 26
            ? new Notification.Builder(context, NOTIFICATION_CHANNEL)
            : new Notification.Builder(context);
        builder.setSmallIcon(R.drawable.ic_viagens_collab)
            .setContentTitle("Miau Viagens")
            .setContentText("Uma viagem compartilhada recebeu alterações.")
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .setAutoCancel(true)
            .setContentIntent(tap);
        manager.notify(NOTIFICATION, builder.build());
    }

    static void cancelNotification(Context context) {
        final NotificationManager manager = notificationManager(context);
        if (manager != null) manager.cancel(NOTIFICATION);
    }
}

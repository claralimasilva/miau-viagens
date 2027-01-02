package br.com.miau.viagens;

import android.os.Handler;
import android.os.Looper;
import com.google.firebase.messaging.FirebaseMessagingService;
import com.google.firebase.messaging.RemoteMessage;

/** An FCM message is an opaque signal; never renders or trusts remote data. */
public final class CollaborationPushService extends FirebaseMessagingService {
    static final String KIND = "viagens_collab_wake_v1";

    @Override public void onMessageReceived(RemoteMessage message) {
        if (message.getData().size() == 1 && KIND.equals(message.getData().get("kind"))) {
            final boolean high = message.getPriority() == RemoteMessage.PRIORITY_HIGH;
            new Handler(Looper.getMainLooper()).post(() ->
                CollaborationBackgroundBridge.kickPush(getApplicationContext(), high));
        }
    }

    @Override public void onNewToken(String token) {
        // A normal authorized pass obtains the current token after validating
        // the session and preserving the existing revision watermark.
        if (CollaborationBackgroundBridge.pushAllowed(this)) {
            new Handler(Looper.getMainLooper()).post(() ->
                CollaborationBackgroundBridge.kick(getApplicationContext()));
        }
    }
}

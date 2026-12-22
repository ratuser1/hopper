package io.github.ratuser1.hopperqa.handover;

import android.app.Activity;
import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.Intent;
import android.net.VpnService;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.ParcelFileDescriptor;

import java.io.IOException;

/** A temporary test VPN. No packets are read, stored or forwarded.
 * On hardware it can only route its own UID, without INTERNET permission. */
public final class Peer extends Activity {
    private static final boolean EMULATOR = Build.HARDWARE.equals("ranchu")
        || Build.HARDWARE.equals("goldfish");

    @Override
    protected void onCreate(Bundle state) {
        super.onCreate(state);
        if (EMULATOR && getIntent().getBooleanExtra("copyExample", false)) {
            getSystemService(ClipboardManager.class).setPrimaryClip(
                ClipData.newPlainText("Hopper QA", "socks5://127.0.0.1:37810#QA"));
            finish();
            return;
        }
        Intent consent = VpnService.prepare(this);
        if (consent == null) start();
        else startActivityForResult(consent, 10);
    }

    @Override
    protected void onActivityResult(int request, int result, Intent data) {
        super.onActivityResult(request, result, data);
        if (request == 10 && result == RESULT_OK) start();
        else finish();
    }

    private void start() {
        startForegroundService(new Intent(this, Hold.class));
        finish();
    }

    public static final class Hold extends VpnService {
        private final Handler handler = new Handler(Looper.getMainLooper());
        private ParcelFileDescriptor tun;

        @Override
        public int onStartCommand(Intent intent, int flags, int id) {
            if (tun != null) return START_NOT_STICKY;
            getSystemService(NotificationManager.class).createNotificationChannel(
                new NotificationChannel("peer", "Handover test", NotificationManager.IMPORTANCE_LOW));
            startForeground(1, new Notification.Builder(this, "peer")
                .setSmallIcon(android.R.drawable.ic_lock_idle_lock)
                .setContentTitle("Hopper QA · temporary VPN")
                .setContentText(EMULATOR ? "Only Hopper." : "Only Hopper QA. Stops after 20 seconds.")
                .build());
            try {
                tun = new Builder()
                    .setSession("Hopper QA · temporary VPN")
                    .addAllowedApplication(EMULATOR ? "io.github.ratuser1.hopper" : getPackageName())
                    .addAddress("192.0.2.30", 32)
                    .addAddress("2001:db8:3::3", 128)
                    .addRoute("0.0.0.0", 0)
                    .addRoute("::", 0)
                    .establish();
                if (tun == null) stopSelf();
                else if (!EMULATOR) handler.postDelayed(this::shutdown, 20000);
            } catch (Exception error) {
                stopSelf();
            }
            return START_NOT_STICKY;
        }

        @Override
        public void onRevoke() {
            handler.post(this::shutdown);
        }

        private void release() {
            handler.removeCallbacksAndMessages(null);
            try {
                if (tun != null) tun.close();
            } catch (IOException ignored) {}
            tun = null;
            stopForeground(STOP_FOREGROUND_REMOVE);
        }

        private void shutdown() {
            release();
            stopSelf();
        }

        @Override
        public void onDestroy() {
            release();
            super.onDestroy();
        }
    }
}

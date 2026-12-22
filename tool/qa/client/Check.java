package io.github.ratuser1.hopperqa;

import android.app.Activity;
import android.net.ConnectivityManager;
import android.net.NetworkCapabilities;
import android.os.Bundle;
import android.util.Log;
import android.view.Gravity;
import android.widget.TextView;

import java.io.BufferedReader;
import java.io.InputStreamReader;
import java.net.DatagramPacket;
import java.net.DatagramSocket;
import java.net.InetSocketAddress;
import java.net.Socket;

import static java.nio.charset.StandardCharsets.UTF_8;

/** Sends fixed markers to reserved test addresses through the emulator VPN. */
public final class Check extends Activity {
    private final StringBuilder report = new StringBuilder("Hopper  ·  QA\n");
    private TextView text;

    @Override
    protected void onCreate(Bundle state) {
        super.onCreate(state);
        text = new TextView(this);
        text.setGravity(Gravity.CENTER);
        text.setTextSize(19);
        text.setBackgroundColor(0xfff4eee3);
        text.setTextColor(0xff3a3228);
        setContentView(text);
        new Thread(this::check, "hopper-qa").start();
    }

    private void log(String result) {
        Log.i("HopperQA", result);
        runOnUiThread(() -> text.setText(report.append('\n').append(result).toString()));
    }

    private void check() {
        ConnectivityManager cm = getSystemService(ConnectivityManager.class);
        NetworkCapabilities network = cm.getNetworkCapabilities(cm.getActiveNetwork());
        boolean vpn = network != null && network.hasTransport(NetworkCapabilities.TRANSPORT_VPN);
        log("VPN = " + vpn);
        if (vpn) {
            for (String address : new String[]{"198.51.100.27", "hopper.test", "2001:db8::27"}) {
                verify(address, false);
            }
            if (getIntent().getBooleanExtra("udp", false)) {
                verify("198.51.100.27", true);
                verify("2001:db8::27", true);
            }
        }
        log("QA finished");
    }

    private void verify(String host, boolean udp) {
        String prefix = (udp ? "UDP " : "") + host + " : ";
        try {
            String response = udp ? datagram(host) : stream(host);
            boolean valid = "OK SOCKS5".equals(response) || (!udp && "OK HTTP".equals(response));
            log(prefix + (valid ? response : "unexpected response"));
        } catch (Exception error) {
            log(prefix + error.getClass().getSimpleName());
        }
    }

    private static String stream(String host) throws Exception {
        try (Socket socket = new Socket()) {
            socket.setSoTimeout(3500);
            socket.connect(new InetSocketAddress(host, 8080), 3500);
            socket.getOutputStream().write("HOPPER-CHECK\n".getBytes(UTF_8));
            return new BufferedReader(new InputStreamReader(socket.getInputStream(), UTF_8)).readLine();
        }
    }

    private static String datagram(String host) throws Exception {
        try (DatagramSocket socket = new DatagramSocket()) {
            socket.setSoTimeout(3500);
            byte[] data = "HOPPER-UDP".getBytes(UTF_8);
            socket.connect(new InetSocketAddress(host, 8090));
            socket.send(new DatagramPacket(data, data.length));
            DatagramPacket reply = new DatagramPacket(new byte[64], 64);
            socket.receive(reply);
            return new String(reply.getData(), 0, reply.getLength(), UTF_8);
        }
    }
}

package com.warsaw.dsufancontrol;

import android.net.LocalSocket;
import android.net.LocalSocketAddress;
import java.io.BufferedReader;
import java.io.InputStreamReader;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;

public final class FanClient {
    private static final String SOCKET_NAME = "dsu_fan";

    public static final class Status {
        public String mode = "auto";
        public int level = 0;
        public String rpm = "0";
        public String temp = "--";
        public String sensor = "";
        public String error = null;

        public String modeLabel() {
            if ("auto".equals(mode)) return "自动 (" + level + "档)";
            if ("0".equals(mode)) return "关闭";
            return mode + "档";
        }
    }

    public static Status getStatus() {
        return send("GET\n");
    }

    public static Status setMode(String mode) {
        return send("SET " + mode + "\n");
    }

    private static Status send(String cmd) {
        Status st = new Status();
        LocalSocket sock = new LocalSocket();
        try {
            sock.connect(new LocalSocketAddress(SOCKET_NAME, LocalSocketAddress.Namespace.RESERVED));
            sock.setSoTimeout(1500);
            OutputStream os = sock.getOutputStream();
            os.write(cmd.getBytes(StandardCharsets.UTF_8));
            os.flush();

            BufferedReader br = new BufferedReader(
                    new InputStreamReader(sock.getInputStream(), StandardCharsets.UTF_8));
            String line = br.readLine();
            if (line == null || line.startsWith("ERR")) {
                st.error = line != null ? line : "无响应";
                return st;
            }
            for (String part : line.trim().split("\\s+")) {
                int eq = part.indexOf('=');
                if (eq <= 0) continue;
                String k = part.substring(0, eq);
                String v = part.substring(eq + 1);
                if ("mode".equals(k)) st.mode = v;
                else if ("level".equals(k)) {
                    try { st.level = Integer.parseInt(v); } catch (Exception ignored) {}
                } else if ("rpm".equals(k)) st.rpm = v;
                else if ("temp".equals(k)) st.temp = v;
                else if ("sensor".equals(k)) st.sensor = v;
            }
        } catch (Exception e) {
            st.error = e.getClass().getSimpleName() + ": " + e.getMessage();
        } finally {
            try { sock.close(); } catch (Exception ignored) {}
        }
        return st;
    }
}

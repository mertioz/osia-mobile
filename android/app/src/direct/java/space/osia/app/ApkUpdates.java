package space.osia.app;

import android.app.Activity;
import android.content.Intent;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.content.pm.Signature;
import android.net.Uri;
import android.os.Build;
import android.provider.Settings;

import androidx.core.content.FileProvider;

import java.io.File;
import java.security.MessageDigest;
import java.util.Arrays;

import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodChannel;

/** Direct distribution only. Android remains the final installation authority. */
public final class ApkUpdates {
    private static final String APP = "space.osia.app";
    private static final String SIGNER =
        "4b6b58ed64aa30daca063a70f0f18139baf505e6ccd5707d25a7c225a8918d40";

    @SuppressWarnings("deprecation")
    private static int signingFlags() {
        return Build.VERSION.SDK_INT >= 28
            ? PackageManager.GET_SIGNING_CERTIFICATES : PackageManager.GET_SIGNATURES;
    }

    @SuppressWarnings("deprecation")
    private static long code(PackageInfo info) {
        return Build.VERSION.SDK_INT >= 28 ? info.getLongVersionCode() : info.versionCode;
    }

    @SuppressWarnings("deprecation")
    private static byte[] signer(PackageInfo info) throws Exception {
        Signature[] signatures = Build.VERSION.SDK_INT >= 28
            ? info.signingInfo.getApkContentsSigners() : info.signatures;
        if (signatures == null || signatures.length != 1) throw new SecurityException();
        return MessageDigest.getInstance("SHA-256").digest(signatures[0].toByteArray());
    }

    private static PackageInfo installed(Activity activity) throws Exception {
        if (!APP.equals(activity.getPackageName())) throw new SecurityException();
        PackageInfo info = activity.getPackageManager().getPackageInfo(APP, signingFlags());
        StringBuilder hex = new StringBuilder();
        for (byte b : signer(info)) hex.append(String.format(java.util.Locale.ROOT, "%02x", b & 255));
        if (!SIGNER.contentEquals(hex)) throw new SecurityException();
        return info;
    }

    private static boolean allowed(Activity activity) {
        return Build.VERSION.SDK_INT < 26 || activity.getPackageManager().canRequestPackageInstalls();
    }

    public static void register(Activity activity, BinaryMessenger messenger) {
        new MethodChannel(messenger, "space.osia.app/direct_update").setMethodCallHandler((call, result) -> {
            try {
                switch (call.method) {
                    case "sdk":
                        installed(activity);
                        result.success(Build.VERSION.SDK_INT);
                        return;
                    case "permission":
                        result.success(allowed(activity));
                        return;
                    case "settings":
                        if (!allowed(activity)) {
                            activity.startActivity(new Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                Uri.parse("package:" + APP)));
                        }
                        result.success(null);
                        return;
                    case "install":
                        Integer expectedCode = call.argument("code");
                        String expectedName = call.argument("version");
                        new Thread(() -> {
                            try {
                                File apk = new File(activity.getCacheDir(), "osia-updates/ready/OSIA-Mobile.apk");
                                PackageInfo current = installed(activity);
                                PackageInfo next = activity.getPackageManager()
                                    .getPackageArchiveInfo(apk.getAbsolutePath(), signingFlags());
                                if (next == null || !APP.equals(next.packageName)
                                    || !next.versionName.equals(expectedName) || code(next) != expectedCode
                                    || code(next) <= code(current) || !Arrays.equals(signer(current), signer(next))) {
                                    throw new SecurityException();
                                }
                                Uri uri = FileProvider.getUriForFile(activity, APP + ".updates", apk);
                                activity.runOnUiThread(() -> {
                                    try {
                                        if (!allowed(activity) || activity.isFinishing() || activity.isDestroyed()) {
                                            throw new SecurityException();
                                        }
                                        Intent view = new Intent(Intent.ACTION_VIEW)
                                            .setDataAndType(uri, "application/vnd.android.package-archive")
                                            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
                                        activity.startActivity(view);
                                        result.success(null);
                                    } catch (Exception failure) {
                                        result.error("install", "Installer unavailable", null);
                                    }
                                });
                            } catch (Exception failure) {
                                activity.runOnUiThread(() -> result.error("verify", "Invalid update package", null));
                            }
                        }, "osia-verify-apk").start();
                        return;
                    default:
                        result.notImplemented();
                }
            } catch (Exception failure) {
                result.error("update", "Update unavailable", null);
            }
        });
    }
}

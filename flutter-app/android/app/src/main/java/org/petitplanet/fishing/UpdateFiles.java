package org.petitplanet.fishing;

import android.app.Activity;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.content.pm.Signature;
import android.net.Uri;
import android.os.Build;
import android.provider.Settings;
import androidx.core.content.FileProvider;
import java.io.File;
import java.io.IOException;
import java.util.Arrays;

/** Only an explicit user action can present an in-place update to the Android installer. */
public final class UpdateFiles extends FileProvider {
    static File folder(Context app) throws IOException {
        File directory=new File(app.getCacheDir(),"updates");
        if(!directory.isDirectory() && !directory.mkdirs())throw new IOException("Update cache unavailable");
        return directory;
    }

    @SuppressWarnings("deprecation")
    private static Signature[] signatures(PackageInfo info) {
        return Build.VERSION.SDK_INT>=28 ? info.signingInfo.getApkContentsSigners() : info.signatures;
    }

    @SuppressWarnings("deprecation")
    static File checked(Context app,String name) throws Exception {
        if(name==null || !name.matches("V1ewMaaPetit-[0-9]{1,6}\\.[0-9]{1,6}\\.[0-9]{1,6}-[a-f0-9]{12}\\.apk"))
            throw new SecurityException("Unexpected update name");
        File folder=folder(app).getCanonicalFile();
        File file=new File(folder,name);
        if(!file.equals(file.getCanonicalFile()) || !file.isFile())throw new SecurityException("Unexpected update file");
        PackageManager pm=app.getPackageManager();
        int flags=Build.VERSION.SDK_INT>=28?PackageManager.GET_SIGNING_CERTIFICATES:PackageManager.GET_SIGNATURES;
        PackageInfo installed=pm.getPackageInfo(app.getPackageName(),flags);
        PackageInfo incoming=pm.getPackageArchiveInfo(file.getAbsolutePath(),flags);
        if(incoming==null || !installed.packageName.equals(incoming.packageName) ||
                !name.startsWith("V1ewMaaPetit-"+incoming.versionName+"-") ||
                (Build.VERSION.SDK_INT>=28?incoming.getLongVersionCode()<installed.getLongVersionCode():incoming.versionCode<installed.versionCode))
            throw new SecurityException("Unexpected package");
        Signature[] current=signatures(installed);
        if(current==null || current.length==0 || !Arrays.equals(current,signatures(incoming)))
            throw new SecurityException("Signature mismatch");
        return file;
    }
    static String present(Activity screen,File file) {
        if(!screen.getPackageManager().canRequestPackageInstalls()){
            screen.startActivity(new Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                Uri.fromParts("package",screen.getPackageName(),null)));
            return "permission";
        }
        Uri uri=FileProvider.getUriForFile(screen,screen.getPackageName()+".updates",file);
        Intent view=new Intent(Intent.ACTION_VIEW).setDataAndType(uri,"application/vnd.android.package-archive")
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
        screen.startActivity(view);
        return "opened";
    }
}

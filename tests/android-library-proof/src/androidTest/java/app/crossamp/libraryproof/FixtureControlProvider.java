package app.crossamp.libraryproof;

import android.content.ContentProvider;
import android.content.ContentValues;
import android.database.Cursor;
import android.net.Uri;
import android.os.Binder;
import android.os.Bundle;
import java.util.Arrays;

/** Separate fixture control plane; never grants document access to the target. */
public final class FixtureControlProvider extends ContentProvider {
    @Override public boolean onCreate() { return true; }
    @Override public String getType(Uri uri) { return null; }
    @Override public Cursor query(Uri uri, String[] projection, String selection, String[] selectionArgs, String sortOrder) { return null; }
    @Override public Uri insert(Uri uri, ContentValues values) { return null; }
    @Override public int update(Uri uri, ContentValues values, String selection, String[] selectionArgs) { return 0; }
    @Override public int delete(Uri uri, String selection, String[] selectionArgs) { return 0; }
    @Override public Bundle call(String method, String arg, Bundle extras) {
        if (!method.startsWith("proof.")) throw new IllegalArgumentException(method);
        String[] packages = getContext().getPackageManager().getPackagesForUid(Binder.getCallingUid());
        if (packages == null || !Arrays.asList(packages).contains("app.crossamp.libraryproof")) throw new SecurityException("Fixture control caller denied");
        long identity = Binder.clearCallingIdentity();
        try {
            return getContext().getContentResolver().call(Uri.parse("content://" + FixtureDocumentsProvider.AUTHORITY), method, arg, extras);
        } finally { Binder.restoreCallingIdentity(identity); }
    }
}

package app.crossamp.libraryproof;

import android.content.Intent;
import android.content.SharedPreferences;
import android.database.Cursor;
import android.database.MatrixCursor;
import android.net.Uri;
import android.os.Binder;
import android.os.Bundle;
import android.os.CancellationSignal;
import android.os.ParcelFileDescriptor;
import android.provider.DocumentsContract;
import android.provider.DocumentsProvider;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileNotFoundException;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.security.MessageDigest;
import java.util.Arrays;
import java.util.HashMap;
import java.util.Locale;
import java.util.Map;

/** Java intentionally: the external test-APK process cannot borrow target Kotlin runtime. */
public final class FixtureDocumentsProvider extends DocumentsProvider {
    public static final String AUTHORITY = "app.crossamp.libraryproof.test.documents";
    private static final String[] COLUMNS = { DocumentsContract.Document.COLUMN_DOCUMENT_ID,
        DocumentsContract.Document.COLUMN_DISPLAY_NAME, DocumentsContract.Document.COLUMN_MIME_TYPE,
        DocumentsContract.Document.COLUMN_SIZE, DocumentsContract.Document.COLUMN_LAST_MODIFIED, DocumentsContract.Document.COLUMN_FLAGS };
    private SharedPreferences settings() { return getContext().getSharedPreferences("fixture", 0); }
    private boolean directory(String id) { return Arrays.asList("library", "library/nested", "outside").contains(id); }

    @Override public boolean onCreate() {
        for (String name : Arrays.asList("tagged.mp3", "replacement.mp3", "fallback.wav", "artwork.png")) {
            File output = new File(getContext().getFilesDir(), name);
            if (output.isFile()) continue;
            try (InputStream input = getContext().getAssets().open(name); FileOutputStream out = new FileOutputStream(output)) {
                byte[] buffer = new byte[16384];
                int count;
                while ((count = input.read(buffer)) != -1) out.write(buffer, 0, count);
            } catch (IOException error) { throw new IllegalStateException("Cannot initialize fixture", error); }
        }
        return true;
    }

    private File source(String id) throws FileNotFoundException {
        if (id.equals("library/tagged") || id.equals("outside/track")) return new File(getContext().getFilesDir(),
            id.equals("library/tagged") && settings().getBoolean("changed", false) ? "replacement.mp3" : "tagged.mp3");
        if (id.equals("library/nested/tone")) return new File(getContext().getFilesDir(), "fallback.wav");
        throw new FileNotFoundException(id);
    }
    private Map<String, Object> values(String id) throws FileNotFoundException {
        if (!directory(id) && !Arrays.asList("library/tagged", "library/nested/tone", "library/notes", "outside/track").contains(id)) {
            throw new FileNotFoundException(id);
        }
        File file = !directory(id) && !id.equals("library/notes") ? source(id) : null;
        String name;
        switch (id) {
            case "library": name = "Proof Library"; break;
            case "library/nested": name = "Nested"; break;
            case "library/tagged": name = settings().getString("mode", "complete").startsWith("application/") ? "non-audio-type.mp3" : "opaque-track"; break;
            case "library/nested/tone": name = "fallback.wav"; break;
            case "library/notes": name = "notes.txt"; break;
            default: name = id.substring(id.lastIndexOf('/') + 1);
        }
        Map<String, Object> result = new HashMap<>();
        result.put(DocumentsContract.Document.COLUMN_DOCUMENT_ID, id);
        result.put(DocumentsContract.Document.COLUMN_DISPLAY_NAME, name);
        result.put(DocumentsContract.Document.COLUMN_MIME_TYPE, directory(id) ? DocumentsContract.Document.MIME_TYPE_DIR :
            id.equals("library/notes") ? "text/plain" : id.equals("library/nested/tone") ? "audio/wav" :
            id.equals("library/tagged") && settings().getString("mode", "complete").startsWith("application/") ? settings().getString("mode", "complete") : "audio/mpeg");
        result.put(DocumentsContract.Document.COLUMN_SIZE, file == null ? 0L : file.length());
        result.put(DocumentsContract.Document.COLUMN_FLAGS, !directory(id) && !settings().getString("mode", "complete").equals("no-write") ? DocumentsContract.Document.FLAG_SUPPORTS_WRITE : 0);
        result.put(DocumentsContract.Document.COLUMN_LAST_MODIFIED,
            1700000000000L + (id.equals("library/tagged") && settings().getBoolean("changed", false) ? 1000L : 0L));
        return result;
    }
    private MatrixCursor cursor(String[] projection) { return new MatrixCursor(projection == null ? COLUMNS : projection); }
    private void add(MatrixCursor cursor, String id) throws FileNotFoundException {
        Map<String, Object> values = values(id);
        Object[] row = new Object[cursor.getColumnCount()];
        for (int index = 0; index < row.length; index++) row[index] = values.get(cursor.getColumnNames()[index]);
        cursor.addRow(row);
    }
    @Override public Cursor queryRoots(String[] projection) {
        String[] names = projection == null ? new String[] { DocumentsContract.Root.COLUMN_ROOT_ID,
            DocumentsContract.Root.COLUMN_DOCUMENT_ID, DocumentsContract.Root.COLUMN_TITLE, DocumentsContract.Root.COLUMN_FLAGS } : projection;
        Map<String, Object> values = new HashMap<>();
        values.put(DocumentsContract.Root.COLUMN_ROOT_ID, "proof");
        values.put(DocumentsContract.Root.COLUMN_DOCUMENT_ID, "library");
        values.put(DocumentsContract.Root.COLUMN_TITLE, "Fixture");
        values.put(DocumentsContract.Root.COLUMN_FLAGS, DocumentsContract.Root.FLAG_SUPPORTS_IS_CHILD);
        Object[] row = new Object[names.length];
        for (int index = 0; index < row.length; index++) row[index] = values.get(names[index]);
        MatrixCursor result = new MatrixCursor(names);
        result.addRow(row);
        return result;
    }
    @Override public Cursor queryDocument(String documentId, String[] projection) throws FileNotFoundException {
        MatrixCursor result = cursor(projection);
        add(result, documentId);
        return result;
    }
    @Override public Cursor queryChildDocuments(String parentId, String[] projection, String sortOrder) throws FileNotFoundException {
        MatrixCursor result = cursor(projection);
        String[] children;
        switch (parentId) {
            // The WAV has a legitimate second appearance at root; canonical
            // snapshot identity must deduplicate its later nested appearance.
            case "library": children = new String[] { "library/tagged", "library/nested", "library/notes", "library/nested/tone" }; break;
            case "library/nested": children = new String[] { "library/nested/tone" }; break;
            case "outside": children = new String[] { "outside/track" }; break;
            default: throw new FileNotFoundException(parentId);
        }
        for (String id : children) add(result, id);
        if (parentId.equals("library/nested")) {
            Bundle extras = new Bundle();
            if (settings().getString("mode", "complete").equals("loading")) extras.putBoolean(DocumentsContract.EXTRA_LOADING, true);
            if (settings().getString("mode", "complete").equals("error")) extras.putString(DocumentsContract.EXTRA_ERROR, "Fixture provider offline");
            result.setExtras(extras);
        }
        result.setNotificationUri(getContext().getContentResolver(), DocumentsContract.buildChildDocumentsUri(AUTHORITY, parentId));
        return result;
    }
    @Override public boolean isChildDocument(String parentId, String documentId) {
        return documentId.equals(parentId) || documentId.startsWith(parentId + "/");
    }
    @Override public ParcelFileDescriptor openDocument(String id, String mode, CancellationSignal signal) throws FileNotFoundException {
        if (mode.equals("r")) return ParcelFileDescriptor.open(source(id), ParcelFileDescriptor.MODE_READ_ONLY);
        if (!mode.equals("rwt")) throw new IllegalArgumentException("Fixture requires truncating writes");
        String failure = settings().getString("mode", "complete");
        int writes = settings().getInt("writes", 0);
        settings().edit().putInt("writes", writes + 1).commit();
        if (failure.equals("fail-write-always") || (failure.equals("fail-write-once") && writes == 0)) {
            try (FileOutputStream out = new FileOutputStream(source(id))) { out.getFD().sync(); }
            catch (IOException error) { throw new IllegalStateException(error); }
            throw new FileNotFoundException("Fixture failed after truncating the document");
        }
        return ParcelFileDescriptor.open(source(id), ParcelFileDescriptor.MODE_READ_WRITE | ParcelFileDescriptor.MODE_TRUNCATE);
    }
    @Override public Bundle call(String method, String arg, Bundle extras) {
        if (!method.startsWith("proof.")) return super.call(method, arg, extras);
        String[] packages = getContext().getPackageManager().getPackagesForUid(Binder.getCallingUid());
        if (packages == null || (!Arrays.asList(packages).contains("app.crossamp.libraryproof") && !Arrays.asList(packages).contains("app.crossamp.libraryproof.test"))) {
            throw new SecurityException("Fixture control caller denied");
        }
        switch (method) {
            case "proof.reset":
                settings().edit().clear().commit();
                for (String name : Arrays.asList("tagged.mp3", "replacement.mp3", "fallback.wav")) {
                    try (InputStream input = getContext().getAssets().open(name); FileOutputStream out = new FileOutputStream(new File(getContext().getFilesDir(), name))) {
                        byte[] bytes = new byte[16384]; int count;
                        while ((count = input.read(bytes)) != -1) out.write(bytes, 0, count);
                        out.getFD().sync();
                    } catch (IOException error) { throw new IllegalStateException(error); }
                }
                break;
            case "proof.mode": settings().edit().putString("mode", arg == null ? "complete" : arg).putInt("writes", 0).commit(); break;
            case "proof.change": settings().edit().putBoolean("changed", true).commit(); break;
            case "proof.revoke": getContext().revokeUriPermission(DocumentsContract.buildTreeDocumentUri(AUTHORITY,
                arg == null ? "library" : arg), Intent.FLAG_GRANT_READ_URI_PERMISSION | Intent.FLAG_GRANT_WRITE_URI_PERMISSION); break;
            case "proof.info":
                Bundle result = new Bundle();
                result.putInt("providerUid", android.os.Process.myUid());
                try (FileInputStream input = new FileInputStream(source(arg == null ? "library/tagged" : arg))) {
                    MessageDigest digest = MessageDigest.getInstance("SHA-256");
                    byte[] buffer = new byte[16384];
                    int count;
                    while ((count = input.read(buffer)) != -1) digest.update(buffer, 0, count);
                    StringBuilder hex = new StringBuilder();
                    for (byte value : digest.digest()) hex.append(String.format(Locale.ROOT, "%02x", value));
                    result.putString("sha256", hex.toString());
                } catch (Exception error) { throw new IllegalStateException(error); }
                return result;
            default: throw new IllegalArgumentException("Unknown fixture control");
        }
        for (String id : Arrays.asList("library", "library/nested")) {
            // Match normal DocumentsProvider notifications: canonical child URIs,
            // including nested IDs that are opaque to the consumer's tree prefix.
            getContext().getContentResolver().notifyChange(DocumentsContract.buildChildDocumentsUri(AUTHORITY, id), null);
        }
        return Bundle.EMPTY;
    }
}

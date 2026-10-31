package app.crossamp.libraryproof;

import android.app.Activity;
import android.content.Intent;
import android.os.Bundle;
import android.provider.DocumentsContract;

/** Runs in the fixture APK UID and returns an actual narrow persisted tree grant. */
public final class GrantActivity extends Activity {
    @Override public void onCreate(Bundle state) {
        super.onCreate(state);
        String tree = getIntent().getStringExtra("tree");
        String document = getIntent().getStringExtra("document");
        if (document != null) {
            setResult(RESULT_OK, new Intent().setData(DocumentsContract.buildDocumentUri(FixtureDocumentsProvider.AUTHORITY, document))
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION | Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION |
                    (getIntent().getBooleanExtra("write", false) ? Intent.FLAG_GRANT_WRITE_URI_PERMISSION : 0)));
            finish();
            return;
        }
        if (tree == null) tree = "library";
        if (tree.equals("cancel")) setResult(RESULT_CANCELED);
        else setResult(RESULT_OK, new Intent().setData(DocumentsContract.buildTreeDocumentUri(FixtureDocumentsProvider.AUTHORITY, tree))
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION | Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION | Intent.FLAG_GRANT_PREFIX_URI_PERMISSION));
        finish();
    }
}

# Generated release notices

About embeds `THIRD_PARTY_NOTICES.txt` (dependency inventory and source locations)
and `LICENSE_TEXTS.txt` (copied dependency licence texts) for offline reading.
The application licence is the root `LICENSE` asset. Flutter package notices
are read from the current build's `NOTICES.Z` to avoid bundling old app grants.
These two generated assets are ignored; do not commit an audit snapshot.

From the repository root, generate current evidence:

```powershell
python tools/release_inventory.py --output build/release-readiness/audit
```

The release preparation step copies the generated index and concatenates the
copied `audit/notices/` texts into this directory before Flutter tests or builds.
Generate them again after dependency, source, licence or package changes.
The matching companion release source/notice bundle must provide the referenced
source materials; embedding the two text files does not embed those archives or
resolve missing source evidence.

See [release licences](../../docs/release-licenses.md) and
[source and relinking](../../docs/release-source-relinking.md) for the full process
and distribution gates. Missing evidence must remain explicit.

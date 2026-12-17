# Windows CRT redistribution evidence

The owner confirmed that CrossAmp is his own individual hobby application. The
[Community 2022 terms, section 1](https://visualstudio.microsoft.com/license-terms/vs2022-ga-community/)
permit an individual to develop and test their own free or paid applications.
Flutter invokes the installed Community compiler; using the Visual Studio IDE
is not required. This owner context is settled; no paid licence is needed for it.

Section 4 permits distribution of the object code on Microsoft's
[VS2022 REDIST list](https://learn.microsoft.com/en-us/visualstudio/releases/2022/redistribution).
That list covers unmodified files under `VC/redist`, excluding debug trees.
CrossAmp adds its own substantial player functionality and ships the runtime
as a dependency. The full
[runtime terms](https://visualstudio.microsoft.com/license-terms/vs2022-cruntime/)
are retained in [the copied text](../licenses/Microsoft-Visual-Cpp-Runtime-2015-2022.txt).
[Provenance](../licenses/windows-crt-provenance.json) records the official original
DOCX URLs/hashes and the complete text extraction method. These terms apply only
to Microsoft's runtime; current CrossAmp application code uses the [CrossAmp Code License](../LICENSE) and its LGPL
libraries retain their modification/replacement rights.

The packager reads the actual build's `CMAKE_GENERATOR_INSTANCE`, then selects
the newest numeric release CRT version in that compiler installation. It accepts
only the reviewed ten-file x64 VC143 DLL set, rejects unexpected files and invalid
PE architecture, copies the DLLs unchanged and records every SHA-256 in
`VC_RUNTIME.json`. It never copies developer debug DLLs or System32 files.
The 2026-10-25 source audit found all ten current files carried valid Microsoft
Authenticode signatures. Their installed folder version is `14.44.35112`, while
the DLL file versions report `14.44.35211.0`; these different version labels
must not be mistaken for modified files.

The installer presents the runtime terms after the CrossAmp Code License.
The portable package includes `RUNTIME_USE_TERMS.txt` with the same component
scope and full text. Both also contain the original copied text and provenance.
Packaging and verification compare staged files and notices to the receipt;
the staged SPDX inventory records the actual runtime version and hashes.
This closes the previously unanswered owner-use/origin/notice slice for newly
staged packages. Historical RC packages are not retrospectively changed.

The separately source-built FFmpeg uses Windows system UCRT imports and carries
its own MinGW/compiler-rt sources and notices. See [source build](ffmpeg-source-build.md)
and [release validation](release-validation.md). Clean-machine runtime testing
and unsigned application trust prompts remain separate acceptance checks.

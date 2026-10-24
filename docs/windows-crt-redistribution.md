# Windows CRT redistribution evidence

The frozen RC+3 staging receipt identifies Microsoft VC143 x64 release CRT
`14.44.35112`, with hashes for its ten app-local DLLs. Their origin is the
installed Visual Studio 2022 `VC/Redist/MSVC/` release tree. Read-only installer
discovery reports Visual Studio Community 2022. This establishes file origin and
edition, not the distributor's eligibility or acceptance of its terms.

Microsoft's [redistribution guidance](https://learn.microsoft.com/en-us/cpp/windows/redistributing-visual-cpp-files)
limits CRT redistribution to licensed Visual Studio users. Its
[VS2022 distributable-code list](https://learn.microsoft.com/en-us/visualstudio/releases/2022/redistribution)
covers unmodified files in `VC/redist`, subject to the edition's licence terms,
and excludes the `debug_nonredist` trees. The packager selects only the installed
x64 release CRT folder; it never copies System32 or developer debug DLLs.
The applicable [Community 2022 terms](https://visualstudio.microsoft.com/license-terms/vs2022-ga-community/)
and [runtime terms](https://visualstudio.microsoft.com/license-terms/vs2022-cruntime/)
remain part of the maintainer's review.

The outstanding owner fact is whether this is an individual project built under
a valid, applicable Community licence, or another valid Visual Studio licence.
The owner was asked this directly; no entitlement is inferred from an installed
IDE. Until confirmed, keep `Microsoft-CRT-redistribution-review` open. No purchase,
licence change or new runtime installation is required by this evidence review.

The separately source-built FFmpeg uses Windows system UCRT imports and carries
its MinGW/compiler-rt source and notices. This does not remove the Flutter/native
application's separate VC143 CRT obligation. See [source build](ffmpeg-source-build.md)
and [release validation](release-validation.md).

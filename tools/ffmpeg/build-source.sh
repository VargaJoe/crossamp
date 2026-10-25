#!/bin/sh
# CrossAmp's separately qualified audio-only FFmpeg candidate. No source patches.
# Run by build_ffmpeg_source.py inside the pinned, network-disabled toolchain.
set -eu
export LC_ALL=C TZ=UTC SOURCE_DATE_EPOCH=1741564800
mkdir -p /tmp/crossamp-ffmpeg /out/evidence /out/notices
cd /tmp/crossamp-ffmpeg
tar xzf /inputs/FFmpeg-db69d06.tar.gz --strip-components=1
cp COPYING.LGPLv2.1 LICENSE.md /out/notices/
x86_64-w64-mingw32-clang --version > /out/evidence/compiler.txt
make --version > /out/evidence/make.txt
cp /opt/llvm-mingw/LICENSE.TXT /out/notices/llvm-mingw-LICENSE.TXT
./configure \
  --arch=x86_64 --target-os=mingw32 --enable-cross-compile \
  --cross-prefix=x86_64-w64-mingw32- --cc=x86_64-w64-mingw32-clang \
  --cxx=x86_64-w64-mingw32-clang++ --ar=llvm-ar --ranlib=llvm-ranlib \
  --nm=llvm-nm --strip=llvm-strip \
  --disable-autodetect --disable-gpl --disable-version3 --disable-nonfree \
  --disable-everything --disable-doc --disable-debug --disable-x86asm \
  --disable-avdevice --disable-postproc --disable-swscale \
  --enable-ffmpeg --enable-static --disable-shared --enable-w32threads \
  --enable-avcodec --enable-avformat --enable-avfilter --enable-swresample \
  --enable-decoder='aac,aac_latm,ac3,ac3_fixed,eac3,alac,flac,mp1float,mp2float,mp3float,mp3adufloat,mp3on4float,opus,vorbis,pcm_*,adpcm_*,wavpack,wmav1,wmav2,wmapro,wmalossless,ape,tta,dsd_*,dca,amrnb,amrwb,speex,atrac3,atrac3p' \
  --enable-demuxer='aac,ac3,eac3,flac,mp3,wav,aiff,ogg,mov,matroska,mpegts,hls,asf,ape,wv,tta,dsf,dsdiff,amr,au' \
  --enable-parser='aac,aac_latm,ac3,dca,flac,mpegaudio,opus,vorbis' \
  --enable-protocol='http,tcp,crypto,pipe,file' \
  --enable-filter='aresample,aformat,anull' \
  --enable-encoder=pcm_f32le --enable-muxer=pcm_f32le \
  --extra-version=crossamp-audio-1 \
  --extra-cflags='-ffile-prefix-map=/tmp/crossamp-ffmpeg=.' \
  --extra-ldflags='-Wl,--no-insert-timestamp' > /out/evidence/configure.txt 2>&1
cp config.h config_components.h /out/evidence/
cp ffbuild/config.mak ffbuild/config.log /out/evidence/
make -j"${JOBS:-2}" ffmpeg.exe > /out/evidence/make.log 2>&1
cp ffmpeg.exe /out/ffmpeg.exe
llvm-objdump -p ffmpeg.exe > /out/evidence/pe-headers.txt
sha256sum ffmpeg.exe > /out/evidence/binary.sha256

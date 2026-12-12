# ffmpeg-audio

Minimal audio-only FFmpeg builds for Windows, Linux, and macOS (x64 and ARM64). They support audio conversion, remuxing, PCM decoding, and spectrogram generation. Binaries are 6.7 to 10.3 MB instead of the ~130 MB of a full build.

| Target | Binary | Archive |
| --- | --- | --- |
| Windows x64 | 8.2 MB (`ffmpeg.exe`) | 3.8 MB (`.zip`) |
| Windows ARM64 | 6.7 MB (`ffmpeg.exe`) | 3.5 MB (`.zip`) |
| Linux x64 | 10.3 MB (`ffmpeg`) | 3.7 MB (`.tar.xz`) |
| Linux ARM64 | 8.4 MB (`ffmpeg`) | 3.3 MB (`.tar.xz`) |
| macOS ARM64 | 7.1 MB (`ffmpeg`) | 2.7 MB (`.tar.xz`) |
| macOS x64 | 8.0 MB (`ffmpeg`) | 3.1 MB (`.tar.xz`) |

All audio libraries link statically:
- **Windows:** needs only DLLs that ship with Windows 10 and 11 (Universal C Runtime, `kernel32`, `shell32`, and `bcrypt`).
- **Linux:** fully static ELF executable (no shared library or glibc version requirement).
- **macOS:** targets macOS 12+, links only `/usr/lib/libSystem.B.dylib`, and is ad-hoc signed.

## What's in it

FFmpeg 9.0.2 with Fraunhofer FDK AAC 2.0.3, LAME 3.100, Opus 1.5.2, libvorbis 1.3.7, libogg 1.3.6 and zlib 1.3.2.

- **Reading:** AAC, ALAC, FLAC, MP1, MP2 and MP3, Opus, Vorbis, WavPack, Monkey's Audio, TAK, TTA, Musepack, WMA (including Pro and Lossless), AC-3 and E-AC-3, DTS, TrueHD and MLP, DSD, TwinVQ, and PCM. The containers are MP4 and M4A, Matroska and WebM, Ogg, WAV and Wave64, AIFF, CAF, ASF, DSF and DSDIFF, Audible AA, and the raw formats of those codecs. Cover art in JPEG, PNG and BMP.
- **Writing:** FLAC, ALAC, AAC (`libfdk_aac` and FFmpeg's `aac`), MP3 (`libmp3lame`), Vorbis (`libvorbis`), Opus (`libopus`), PCM WAV, and PNG for cover art and spectrograms. The containers are FLAC, MP3, M4A and MP4, Ogg and Opus, WAV, Matroska and WebM, ADTS, raw 32-bit float, and images.
- **Filters:** resampling and sample format conversion, `pan`, `showspectrumpic`, `atrim`, `volume` and `amix`, and the `aevalsrc`, `sine`, `anoisesrc` and `anullsrc` sources the apps' tests use.

`build.sh` lists every component with what needs it. There's no video encoding or decoding apart from cover art, no network access, and no `ffprobe` or `ffplay`.

## Building

Windows and Linux targets build in Docker (`Dockerfile` uses Ubuntu 24.04 with [llvm-mingw](https://github.com/mstorsjo/llvm-mingw) and GCC):

```powershell
.\build.ps1                           # Windows and Linux, x64 and ARM64
.\build.ps1 -Target win-x64,linux-x64
```

macOS targets build directly on macOS with Xcode Command Line Tools (`automake`, plus `nasm` for `macos-x64`):

```bash
bash ./build.sh macos-arm64
bash ./build.sh macos-x64
```

Archives land in `dist/`. Source tarballs are cached in `.cache/sources` and checked against the SHA-256 hashes in `versions.sh`. To verify `FFMPEG_COMPONENTS` without compiling, pass `CHECK_ONLY=1`:

```powershell
docker run --rm -v "${PWD}:/work" -e BUILD_DIR=/tmp/build -e CHECK_ONLY=1 ffmpeg-audio-build bash /work/build.sh win-x64
```

## Testing

`test.ps1` runs on Windows, Linux, and macOS with PowerShell 7. It checks audio decoding, conversion, remuxing, cover art preservation, and spectrogram generation:

```powershell
pwsh ./test.ps1 -Ffmpeg dist/ffmpeg-9.0.2-audio-win-x64/ffmpeg.exe -Reference C:\path\to\full\ffmpeg.exe
pwsh ./test.ps1 -Ffmpeg dist/ffmpeg-9.0.2-audio-linux-x64/ffmpeg -Reference /path/to/full/ffmpeg
pwsh ./test.ps1 -Ffmpeg dist/ffmpeg-9.0.2-audio-macos-arm64/ffmpeg -Reference /path/to/full/ffmpeg
```

The reference is any full FFmpeg build used to generate inputs this build cannot write (such as WMA, AC-3, WavPack, and files with cover art). CI runs the suite natively on all six platforms (`windows-latest`, `windows-11-arm`, `ubuntu-24.04`, `ubuntu-24.04-arm`, `macos-15`, and `macos-15-intel`).

Use `-vn` when converting files with cover art to Vorbis or Opus. Without it, ffmpeg may try to encode the cover as a Theora video stream in the Ogg file. This build has no Theora encoder.

## Releases

Pushing a tag such as `v9.0.2-2` builds all six targets, verifies minimal OS dependencies, runs `test.ps1` natively on each platform, and attaches the archives to a GitHub release.

## Licenses

The build is LGPL 2.1 or later, because it includes no GPL parts. Each archive has the licenses of FFmpeg and every library in `licenses/`, and `BUILD.txt` with the versions, source links, and FFmpeg's configure options.

FDK AAC is under Fraunhofer's own license. It allows free redistribution in source and binary form, but grants no patent rights. FFmpeg's configure only treats FDK AAC as "nonfree" in GPL builds, so this build doesn't need `--enable-nonfree`.

The FFmpeg, FDK AAC, and library sources are the tarballs in `versions.sh`, unmodified except for two build fixes in `build.sh`: LAME's `config.sub` and `config.guess` are replaced with current ones, and `lame_init_old` is removed from LAME's export list.

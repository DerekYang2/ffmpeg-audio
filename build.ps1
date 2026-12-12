# Builds ffmpeg in Docker. Results go to dist\.
#   .\build.ps1                     Windows and Linux, x64 and ARM64
#   .\build.ps1 -Target win-x64
#   .\build.ps1 -Target linux-x64,linux-arm64
param(
    [ValidateSet('win-x64', 'win-arm64', 'linux-x64', 'linux-arm64')]
    [string[]] $Target = @('win-x64', 'win-arm64', 'linux-x64', 'linux-arm64')
)

$ErrorActionPreference = 'Stop'

docker build -t ffmpeg-audio-build $PSScriptRoot
if ($LASTEXITCODE -ne 0) { throw 'docker build failed' }

foreach ($t in $Target) {
    docker run --rm -v "${PSScriptRoot}:/work" -e BUILD_DIR=/tmp/build ffmpeg-audio-build bash /work/build.sh $t
    if ($LASTEXITCODE -ne 0) { throw "The $t build failed" }
}

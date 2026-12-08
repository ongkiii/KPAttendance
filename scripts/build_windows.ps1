$ErrorActionPreference = "Stop"

$RootDir = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$WindowsDir = Join-Path $RootDir "Windows"
$SolutionPath = Join-Path $WindowsDir "KPAttendance.sln"
$AppProjPath = Join-Path $WindowsDir "src\KPAttendance.Windows\KPAttendance.Windows.csproj"
$IssPath = Join-Path $WindowsDir "installer\KPAttendance.iss"
$BuildDir = Join-Path $RootDir "build"
$PublishDir = Join-Path $BuildDir "win-x64-publish"

$AppVersion = $env:APP_VERSION
if ([string]::IsNullOrWhiteSpace($AppVersion)) {
    $VersionFile = Join-Path $RootDir "VERSION"
    if (Test-Path $VersionFile) {
        $AppVersion = (Get-Content $VersionFile -Raw).Trim()
    } else {
        $AppVersion = "1.1.11"
    }
}
$AppVersion = $AppVersion.TrimStart("v", "V")

$BuildNumber = $env:BUILD_NUMBER
if ([string]::IsNullOrWhiteSpace($BuildNumber)) {
    $BuildNumber = (git -C $RootDir rev-list --count HEAD 2>$null)
    if ([string]::IsNullOrWhiteSpace($BuildNumber)) { $BuildNumber = "1" }
}
$BuildNumber = $BuildNumber.Trim()

New-Item -ItemType Directory -Force -Path $BuildDir | Out-Null
if (Test-Path $PublishDir) {
    Remove-Item -Recurse -Force $PublishDir
}

Write-Host "1/3 Running .NET 8 Windows core unit tests..."
dotnet test $SolutionPath -c Release --verbosity normal
if ($LASTEXITCODE -ne 0) { throw "dotnet test failed with exit code $LASTEXITCODE" }

Write-Host "2/3 Publishing KPAttendance WPF app v$AppVersion (build $BuildNumber)..."
dotnet publish $AppProjPath `
    -c Release `
    -r win-x64 `
    --self-contained true `
    -p:PublishSingleFile=false `
    -p:KpVersion=$AppVersion `
    -p:KpBuildNumber=$BuildNumber `
    -o $PublishDir
if ($LASTEXITCODE -ne 0) { throw "dotnet publish failed with exit code $LASTEXITCODE" }

$IsccCmd = Get-Command iscc -ErrorAction SilentlyContinue
$IsccExe = if ($IsccCmd) { $IsccCmd.Source } else { "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe" }
if (-not (Test-Path $IsccExe)) {
    throw "Inno Setup Compiler (ISCC.exe) not found."
}

$SetupBaseName = "KPAttendance-v$AppVersion-Windows-Setup"
$SetupExePath = Join-Path $BuildDir "$SetupBaseName.exe"
if (Test-Path $SetupExePath) {
    Remove-Item -Force $SetupExePath
}

Write-Host "3/3 Building Inno Setup installer $SetupBaseName.exe..."
& $IsccExe `
    "/DMyAppVersion=$AppVersion" `
    "/DMyPublishDir=$PublishDir" `
    "/DMyOutputDir=$BuildDir" `
    "/DMyOutputBaseFilename=$SetupBaseName" `
    $IssPath
if ($LASTEXITCODE -ne 0) { throw "ISCC failed with exit code $LASTEXITCODE" }

if (-not (Test-Path $SetupExePath)) {
    throw "Expected installer was not produced at $SetupExePath"
}

Write-Host "Built Windows Installer: $SetupExePath"

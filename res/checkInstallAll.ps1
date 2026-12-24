# First make sure script is running as admin
param (
    [string]$WorkingDir
)

# Define log file path
$logFile = "C:\viavr-install.log"
$failedInstalls = @()

# Function to log messages
function Write-Log {
    param (
        [string]$message
    )
    $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    "$timestamp - $message" | Out-File -FilePath $logFile -Append -Encoding utf8
}

function Check-Admin {
    return ([bool](New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator))
}

function Relaunch-AsAdmin {
    Push-Location $PSScriptRoot
    $workingDir = (Get-Location).Path
    $scriptPath = "$workingDir\checkInstallAll.ps1"
    Start-Process -FilePath "powershell.exe" `
                -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$scriptPath`" -WorkingDir `"$workingDir`"" `
                -Verb RunAs
    exit
}

function Check-Command {
    param (
        [string]$commandLine
    )
    try {
        $parts = $commandLine -split " "
        & $parts[0] $parts[1..$parts.Length] > $null 2>&1
        return $true
    } catch {
        return $false
    }
}

# Add a directory to the PATH of the machine and of the current session, keeping all other entries
function Add-ToPath {
    param (
        [string]$directory
    )

    $machinePath = [System.Environment]::GetEnvironmentVariable("Path", [System.EnvironmentVariableTarget]::Machine)
    if (($machinePath -split ";").TrimEnd("\") -notcontains $directory) {
        [System.Environment]::SetEnvironmentVariable("Path", $machinePath.TrimEnd(";") + ";$directory", [System.EnvironmentVariableTarget]::Machine)
    }
    if (($env:Path -split ";").TrimEnd("\") -notcontains $directory) {
        $env:Path += ";$directory"
    }
}

function Install-Software {
    param (
        [string]$Name,
        [scriptblock]$InstallScript,
        [scriptblock]$CheckInstalled
    )

    Write-Host "Checking if $Name is already installed..."
    Write-Log "Checking if $Name is already installed..."

    if (&$CheckInstalled) {
        Write-Host "$Name is already installed. Skipping installation." -ForegroundColor Green
        Write-Log "$Name is already installed. Skipping installation."
        return
    }

    Write-Host "Starting installation: $Name"
    Write-Log "Starting installation: $Name"

    $stopwatch = [System.Diagnostics.Stopwatch]::StartNew()
    &$InstallScript
    $stopwatch.Stop()

    if (&$CheckInstalled) {
        Write-Host "$Name installation completed in $($stopwatch.Elapsed.TotalSeconds) seconds." -ForegroundColor Green
        Write-Log "$Name installation took: $($stopwatch.Elapsed.TotalSeconds) seconds"
    } else {
        if ($Name -eq "Reticulum Dependencies") {
            # cannot detect reliably detect whether successful.
        } else {
            Write-Log "$Name installation failed."
            $global:failedInstalls += $Name
        }
    }
}

# Returns whether the download succeeded
function Download-File {
    param (
        [string]$url,
        [string]$destination
    )

    Write-Host "Starting download..."

    # Try using BitsTransfer
    try {
        Write-Log "Using BitsTransfer..."
        Start-BitsTransfer -Source $url -Destination $destination -ErrorAction Stop
        Write-Host "Download completed." -ForegroundColor Green
        return $true
    } catch {
        Write-Log "BitsTransfer failed: $_" -ForegroundColor Red
    }

    # Try using WebClient if BitsTransfer fails
    try {
        Write-Log "Using WebClient..."
        $webClient = New-Object System.Net.WebClient
        $webClient.DownloadFile($url, $destination)
        Write-Host "Download completed." -ForegroundColor Green
        return $true
    } catch {
        Write-Host "WebClient failed: $_" -ForegroundColor Red
    }

    # Finally, try using Invoke-WebRequest if both above methods fail
    try {
        Write-Log "Using Invoke-WebRequest..."
        Invoke-WebRequest -Uri $url -OutFile $destination -ErrorAction Stop
        Write-Host "Download completed." -ForegroundColor Green
        return $true
    } catch {
        Write-Host "Invoke-WebRequest failed: $_" -ForegroundColor Red
        Write-Host "All download methods failed." -ForegroundColor Red
        return $false
    }
}

# Download a file and verify its SHA-256 checksum. Reuses a previous download if it is intact.
function Get-VerifiedFile {
    param (
        [string]$url,
        [string]$destination,
        [string]$sha256
    )

    if ((Test-Path $destination) -and ((Get-FileHash -Path $destination -Algorithm SHA256).Hash -eq $sha256)) {
        Write-Host "Already downloaded: $destination" -ForegroundColor Green
        return $true
    }

    Download-File -url $url -destination $destination | Out-Null

    if ((Test-Path $destination) -and ((Get-FileHash -Path $destination -Algorithm SHA256).Hash -eq $sha256)) {
        return $true
    }

    Write-Host "Download is incomplete or corrupted: $url" -ForegroundColor Red
    Write-Log "Checksum verification failed: $url"
    return $false
}

# Unpack a zip file without its top-level folder. The destination only appears once extraction succeeded.
function Install-ZipPackage {
    param (
        [string]$zipPath,
        [string]$stagingDir,
        [string]$destination
    )

    if (Test-Path $stagingDir) {
        Remove-Item -Path $stagingDir -Recurse -Force
    }
    New-Item -ItemType Directory -Path $stagingDir -Force | Out-Null

    # Use the tar that ships with Windows. Other versions on the PATH (e.g. from Git) cannot read zip files.
    & $windowsTar -xf $zipPath -C $stagingDir --strip-components 1 | Out-Null
    if ($LASTEXITCODE -ne 0) {
        Write-Host "Failed to extract $zipPath" -ForegroundColor Red
        Write-Log "Failed to extract $zipPath"
        Remove-Item -Path $stagingDir -Recurse -Force
        return $false
    }

    # Replace leftovers of an incomplete installation
    if (Test-Path $destination) {
        Remove-Item -Path $destination -Recurse -Force
    }
    New-Item -ItemType Directory -Path (Split-Path $destination -Parent) -Force | Out-Null
    Move-Item -Path $stagingDir -Destination $destination
    return $true
}

# Locate the Android folder of the installed Unity editor (standalone installer or Unity Hub)
function Get-AndroidPlayerPath {
    foreach ($editorDir in @("C:\Program Files\Unity 2021.3.45f2\Editor", "C:\Program Files\Unity\Hub\Editor\2021.3.45f2\Editor")) {
        if (Test-Path "$editorDir\Unity.exe") {
            return "$editorDir\Data\PlaybackEngines\AndroidPlayer"
        }
    }
    return $null
}

$windowsTar = "$env:SystemRoot\System32\tar.exe"
if (Test-Path "$env:SystemRoot\Sysnative\tar.exe") {
    $windowsTar = "$env:SystemRoot\Sysnative\tar.exe"   # real System32 when running in 32-bit PowerShell
}

# Android build tools required by Unity 2021.3.45f2. Unity's Android support installer does not include them.
# When updating Unity, check https://docs.unity3d.com/2021.3/Documentation/Manual/android-supported-dependency-versions.html
# 'folder' is relative to the AndroidPlayer folder, 'marker' is a file that exists if the package is installed.
$androidRepository = "https://dl.google.com/android/repository"
$androidPackages = @(
    @{ name = "OpenJDK 11.0.14.1"; folder = "OpenJDK"; marker = "bin\java.exe"
       url = "https://github.com/adoptium/temurin11-binaries/releases/download/jdk-11.0.14.1%2B1/OpenJDK11U-jdk_x64_windows_hotspot_11.0.14.1_1.zip"
       sha256 = "3e7da701aa92e441418299714f0ed6db10c3bb1e2db625c35a2c2cd9cc619731" },
    @{ name = "Android NDK r21d"; folder = "NDK"; marker = "source.properties"
       url = "$androidRepository/android-ndk-r21d-windows-x86_64.zip"
       sha256 = "18335e57f8acab5a4acf6a2204130e64f99153015d55eb2667f8c28d4724d927" },
    @{ name = "Android SDK Build Tools 34.0.0"; folder = "SDK\build-tools\34.0.0"; marker = "aapt2.exe"
       url = "$androidRepository/build-tools_r34-windows.zip"
       sha256 = "9be665ad74ef22bf0e489b37db465074484df79b95f26d759945d5c25a47b326" },
    @{ name = "Android SDK Command-line Tools 6.0"; folder = "SDK\cmdline-tools\6.0"; marker = "bin\sdkmanager.bat"
       url = "$androidRepository/commandlinetools-win-8092744_latest.zip"
       sha256 = "5de99ed67cb2e30fe443baf8b282d1b0b6247d0c25c6d888a7e8657b3b35c281" },
    @{ name = "Android SDK Platform Tools 32.0.0"; folder = "SDK\platform-tools"; marker = "adb.exe"
       url = "$androidRepository/platform-tools_r32.0.0-windows.zip"
       sha256 = "41f4c7512b32cbb3f8c624c20b56326abb692a6f169b03b4b63b6c5a6fdbb08c" },
    @{ name = "Android SDK Tools 26.1.1"; folder = "SDK\tools"; marker = "source.properties"
       url = "$androidRepository/sdk-tools-windows-4333796.zip"
       sha256 = "7e81d69c303e47a4f0e748a6352d85cd0c8fd90a5a95ae4e076b5e5f960d3c7a" },
    @{ name = "Android SDK Platform 33"; folder = "SDK\platforms\android-33"; marker = "android.jar"
       url = "$androidRepository/platform-33-ext3_r03.zip"
       sha256 = "b32b10f787867987f03ae8e101d217e053a9065b7136379fb353b388379aed1d" },
    @{ name = "Android SDK Platform 34"; folder = "SDK\platforms\android-34"; marker = "android.jar"
       url = "$androidRepository/platform-34-ext7_r03.zip"
       sha256 = "16fdb74c55e59ae3ef52def135aec713508467bd56d7dabcd8c9be31fa8b20f3" },
    @{ name = "Android SDK Platform 35"; folder = "SDK\platforms\android-35"; marker = "android.jar"
       url = "$androidRepository/platform-35_r02.zip"
       sha256 = "0988cacad01b38a18a47bac14a0695f246bc76c1b06c0eeb8eb0dc825ab0c8e0" }
)



### START ###

Write-Host "We're now installing software required for VIA-VR. Please ensure you have a stable internet connection." -ForegroundColor Yellow
Write-Host "IMPORTANT: Follow all instructions carefully and confirm prompts by pressing 'Y' and Enter when asked." -ForegroundColor Yellow
Write-Host "This process may take a while. Please do not close any pop-up windows." -ForegroundColor Yellow
$null = $Host.UI.RawUI.FlushInputBuffer()   # prevents previous repeated enter presses to skip pause
Pause

if (-not (Check-Admin)) {
    Write-Host "Script is not running as administrator. Restarting with administrator rights, please confirm the prompt." -ForegroundColor Yellow
    $null = $Host.UI.RawUI.FlushInputBuffer()   # prevents previous repeated enter presses to skip pause
    Pause
    Relaunch-AsAdmin
} else {
    Write-Host "Script is running as administrator." -ForegroundColor Green
    Write-Log "Script is running as administrator."
}

if (![string]::IsNullOrEmpty($WorkingDir)) {
    Set-Location $WorkingDir
}

Write-Log "Installation process started."
Start-Transcript -Path "C:\viavr-install-transcript.log" -Append

### GIT ###
Install-Software -Name "Git" -InstallScript {
    & "$PWD\dependenciesScripts\Git\gitInstaller.ps1"

    Add-ToPath "C:\Program Files\Git\cmd"
} -CheckInstalled {
    Test-Path "C:\Program Files\Git\cmd\git.exe"
}

### NODE ###
$nodeAvailable = $true
Install-Software -Name "Node.js" -InstallScript {
    & "$PWD\dependenciesScripts\Node\nodeInstaller.ps1"
    Write-Host "Press enter to continue."
    
    # Add Node.js to the PATH
    $nodePath = "C:\Program Files\nodejs"
    if (!(Test-Path $nodePath)) {
        Write-Host "Node.js installation directory not found at $nodePath. Ensure Node.js installed correctly." -ForegroundColor Red
        Write-Log "Node.js not found in path after installation."
        $global:failedInstalls += "Node.js"
        $nodeAvailable = $false
    }
    else {
        Add-ToPath $nodePath

        # Verify installation
        node -v
    }
} -CheckInstalled {
    if (Check-Command -command "node -v") {
        $nodeVersion = node -v 2>$null
        if ($nodeVersion -match "^v22\.") {
            return $true
        } elseif ($nodeVersion) {
            Write-Host "Detected Node.js version: $nodeVersion. Please uninstall it and rerun the installer." -ForegroundColor Red
            $null = $Host.UI.RawUI.FlushInputBuffer()   # prevents previous repeated enter presses to skip pause
            Pause
            exit
        }
        return $false
    } else {
        return $false
    }
}

### YARN ###
if ($nodeAvailable) {
    Install-Software -Name "Yarn" -InstallScript {
        Write-Host "Yarn is not accessible. Trying to enable corepack..." -ForegroundColor Yellow
        Write-Host "Please press enter to install yarn." -ForegroundColor Yellow
        corepack enable
        yarn -v
    } -CheckInstalled {
        Write-Host "Please press enter to continue." -ForegroundColor Yellow
        Check-Command -command "yarn -v"
    }
}

### Reticulum Dependencies ###
Install-Software -Name "Reticulum Dependencies" -InstallScript {
    Push-Location ".\plugins\viavr-reticulum\"
    & ".\run_check_install.ps1"
    Pop-Location
} -CheckInstalled {
    $false  # No reliable way to check this; always run
}

### Visual Studio ###
Install-Software -Name "Visual Studio" -InstallScript {
    & "$PWD\dependenciesScripts\VSC\vscInstaller.ps1"
} -CheckInstalled {
    Test-Path "C:\Program Files (x86)\Microsoft Visual Studio\Installer\vswhere.exe"
}

### Unity Hub ###
Install-Software -Name "Unity Hub" -InstallScript {
    $unityHubInstaller = "$env:TEMP\UnityHubSetup-x64.exe"
    $unityHubURL = "https://public-cdn.cloud.unity3d.com/hub/prod/UnityHubSetup-x64.exe"

    # Download Unity Hub installer
    Write-Host "Downloading Unity Hub..."
    if (Test-Path $unityHubInstaller) {
        Remove-Item -Path $unityHubInstaller -Force   # Never run a leftover of an earlier download
    }
    if (-not (Download-File -url $unityHubURL -destination $unityHubInstaller)) {
        Write-Host "Unity Hub could not be downloaded. Skipping installation." -ForegroundColor Red
        Write-Log "Unity Hub download failed: $unityHubURL"
        return
    }

    # Run the installer silently and wait for completion
    Write-Host "Installing Unity Hub..."
    Start-Process -FilePath $unityHubInstaller -ArgumentList "/S" -Wait
} -CheckInstalled {
    Test-Path "C:\Program Files\Unity Hub\Unity Hub.exe"
}

### Unity ###
Install-Software -Name "Unity" -InstallScript {
    $unityPluginsDir = "$PWD\plugins\unity"

    # Ensure the directory exists
    if (!(Test-Path $unityPluginsDir)) {
        New-Item -ItemType Directory -Path $unityPluginsDir -Force | Out-Null
    }
    
    # Official installers from Unity. The URL contains the changeset of the Unity version.
    $unityDownloadUrl = "https://download.unity3d.com/download_unity/88f88f591b2e"
    $filesToDownload = @(
        @{ url = "$unityDownloadUrl/Windows64EditorInstaller/UnitySetup64-2021.3.45f2.exe"
           destination = "$unityPluginsDir\UnitySetup64-2021.3.45f2.exe"
           sha256 = "ac7b45ed97d59f173d70a993362c84909c8c4b63280bd4cc30f9a5989abf2596" },
        @{ url = "$unityDownloadUrl/TargetSupportInstaller/UnitySetup-Android-Support-for-Editor-2021.3.45f2.exe"
           destination = "$unityPluginsDir\UnitySetup-Android-Support-for-Editor-2021.3.45f2.exe"
           sha256 = "7d5e13f97c93718d4bc452c24a721ac845a1104e04a4e4747199a9b5a0dfe100" }
    )

    # Download files. Do not install anything if a download is broken.
    foreach ($file in $filesToDownload) {
        if (-not (Get-VerifiedFile -url $file.url -destination $file.destination -sha256 $file.sha256)) {
            return
        }
    }

    Write-Host "Installing Unity. This will take a while, please wait..."

    # Install Unity Editor silently and wait for completion
    Start-Process -FilePath "$PWD\plugins\unity\UnitySetup64-2021.3.45f2.exe" -ArgumentList "/S" -Wait

    # Install Android Support for Unity Editor silently and wait for completion
    Write-Host "Installing Android support for Unity..."
    Write-Log "Installing Android support for Unity..."
    Start-Process -FilePath "$PWD\plugins\unity\UnitySetup-Android-Support-for-Editor-2021.3.45f2.exe" -ArgumentList "/S" -Wait

    Write-Log "Unity installed"

} -CheckInstalled {
    (Test-Path "C:\Program Files\Unity 2021.3.45f2\Editor\Unity.exe") -or (Test-Path "C:\Program Files\Unity\Hub\Editor\2021.3.45f2\Editor\Unity.exe")
}

### Android Build Tools ###
Install-Software -Name "Android Build Tools" -InstallScript {
    $androidPlayerPath = Get-AndroidPlayerPath
    if (-not $androidPlayerPath) {
        Write-Host "Unity was not found. Cannot install the Android build tools." -ForegroundColor Red
        return
    }

    $downloadDir = "$PWD\plugins\unity"
    New-Item -ItemType Directory -Path $downloadDir -Force | Out-Null

    Write-Host "Downloading and installing the Android build tools (about 1.9 GB). This will take a while, please wait..."
    Write-Host "The Android SDK is subject to Google's license: https://developer.android.com/studio/terms" -ForegroundColor Yellow

    foreach ($package in $androidPackages) {
        $destination = "$androidPlayerPath\$($package.folder)"
        if (Test-Path "$destination\$($package.marker)") {
            Write-Host "$($package.name) is already installed." -ForegroundColor Green
            continue
        }

        Write-Host "Installing $($package.name)..."
        Write-Log "Installing $($package.name)..."
        $zipPath = "$downloadDir\$($package.url.Split('/')[-1])"
        if (-not (Get-VerifiedFile -url $package.url -destination $zipPath -sha256 $package.sha256)) {
            continue
        }
        if (Install-ZipPackage -zipPath $zipPath -stagingDir "$androidPlayerPath\tmp" -destination $destination) {
            Remove-Item -Path $zipPath -Force
        }
    }
} -CheckInstalled {
    $androidPlayerPath = Get-AndroidPlayerPath
    if (-not $androidPlayerPath) {
        return $false
    }
    foreach ($package in $androidPackages) {
        if (-not (Test-Path "$androidPlayerPath\$($package.folder)\$($package.marker)")) {
            return $false
        }
    }
    return $true
}

### Unity License ###
Write-Host ""
Write-Host "For VIA-VR to work you need a Unity account and a valid license. Please do the following steps now." -ForegroundColor Yellow
Write-Host "1. Start the application 'Unity Hub' that has been installed on your computer." -ForegroundColor Yellow
Write-Host "2. Please sign in or create an account. You do not have to install a version of Unity." -ForegroundColor Yellow
Write-Host "3. Once logged in, go to preferences -> licenses and make sure you have a valid license (e.g. a free personal license)." -ForegroundColor Yellow
Write-Host "4. Start the application 'Unity 2021.3.45f2' that has been installed on your computer. You should not get any error messages. If you do please check your license as mentioned above." -ForegroundColor Yellow
Write-Host "Please press enter and continue once you have a valid Unity license." -ForegroundColor Yellow
$null = $Host.UI.RawUI.FlushInputBuffer()   # prevents previous repeated enter presses to skip pause
Pause


### COMPLETION ###
if ($failedInstalls.Count -gt 0) {
    Write-Host "The following installations failed: $($failedInstalls -join ', ')" -ForegroundColor Red
    Write-Host "Please retry running the script or manually install the missing software." -ForegroundColor Yellow
    Write-Log "Failed installations: $($failedInstalls -join ', ')"
}

Write-Host "Installation complete. Press Enter to exit." -ForegroundColor Green
Write-Log "Installation process completed."
Stop-Transcript

$null = $Host.UI.RawUI.FlushInputBuffer()   # prevents previous repeated enter presses to skip pause
Pause

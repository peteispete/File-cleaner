Set-StrictMode -Version Latest
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName Microsoft.VisualBasic
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase

$ScriptDir = if (-not [string]::IsNullOrEmpty($PSScriptRoot)) { $PSScriptRoot } else { (Get-Location).Path }
$ReviewJsonPath = [System.IO.Path]::Combine($ScriptDir, "review.json")
$CheckedJsonPath = [System.IO.Path]::Combine($ScriptDir, "checked.json")
$ScanCacheJsonPath = [System.IO.Path]::Combine($ScriptDir, "scan-cache.json")

$Folders = @(
    [System.IO.Path]::Combine($env:USERPROFILE, "Downloads"),
    [System.IO.Path]::Combine($env:USERPROFILE, "Pictures"),
    [System.IO.Path]::Combine($env:USERPROFILE, "Videos")
)
$DownloadsFolder = [System.IO.Path]::Combine($env:USERPROFILE, "Downloads")
$OneDaySeconds = 24 * 60 * 60

$ExcludedExts = @(".mkv")

$BlacklistKeywords = @(
    "gt auto clicker",
    "autoclicker",
    "auto clicker",
    "steam",
    "bambu studio",
    "bambu",
    "hackatime",
    "hack club",
    "wakatime",
    "aircrack",
    "basketball",
    "riko_project",
    "gpt-sovits"
)

$AutoKeepStems = @(
    "readme",
    "license",
    "licence",
    "authors",
    "author",
    "contributors",
    "credits"
)

$IgnoreParenTags = @("ams")

$ImageExts   = @(".jpg", ".jpeg", ".png", ".gif", ".bmp", ".webp")
$VideoExts   = @(".mp4", ".mov", ".avi", ".wmv", ".webm", ".m4v")
$TextExts    = @(".txt", ".md", ".csv", ".py", ".json", ".log")
$Model3DExts = @(".stl", ".obj", ".3mf", ".step", ".stp")

$CopySuffixRegex      = [regex]::new("(?:\s*\([^()]+\))+$")
$ParenGroupRegex      = [regex]::new("\(([^()]+)\)")
$CopyWordRegex        = [regex]::new("^(?:copy(?:\s*\d+)?|\(\s*copy\s*\d*\s*\)|duplicate(?:\s*\d+)?)$", [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
$BasketballVRegex     = [regex]::new("\bbasketball\s*v\b", [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
$TorWordRegex         = [regex]::new("\btor\b", [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
$StepPointRegex       = [regex]::new("CARTESIAN_POINT\s*\(\s*'[^']*'\s*,\s*\(\s*([+-]?\d+(?:\.\d+)?(?:[eE][+-]?\d+)?)\s*,\s*([+-]?\d+(?:\.\d+)?(?:[eE][+-]?\d+)?)\s*,\s*([+-]?\d+(?:\.\d+)?(?:[eE][+-]?\d+)?)\s*\)", [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
$StepPolylineRegex    = [regex]::new("POLYLINE\s*\(\s*'[^']*'\s*,\s*\(\s*([^()]+)\s*\)", [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
$StepEntityRefRegex   = [regex]::new("#(\d+)")

# Black & purple palette
$BgDark       = [System.Drawing.ColorTranslator]::FromHtml("#0c0914")
$BgPanel      = [System.Drawing.ColorTranslator]::FromHtml("#161024")
$BgElevated   = [System.Drawing.ColorTranslator]::FromHtml("#221738")
$PurpleAccent = [System.Drawing.ColorTranslator]::FromHtml("#7c3aed")
$PurpleBright = [System.Drawing.ColorTranslator]::FromHtml("#9f67ff")
$PurpleDark   = [System.Drawing.ColorTranslator]::FromHtml("#4c1d95")
$FgText       = [System.Drawing.ColorTranslator]::FromHtml("#f3e8ff")
$FgMuted      = [System.Drawing.ColorTranslator]::FromHtml("#b794f4")

function Normalize-ComparablePath {
    param([string]$FilePath)
    if ([string]::IsNullOrWhiteSpace($FilePath)) { return "" }
    try {
        return [System.IO.Path]::GetFullPath($FilePath.Trim()).TrimEnd('\', '/').ToLowerInvariant()
    }
    catch {
        return $FilePath.Trim().TrimEnd('\', '/').ToLowerInvariant()
    }
}

function Get-PairKey {
    param([string]$LeftPath, [string]$RightPath)
    $a = Normalize-ComparablePath -FilePath $LeftPath
    $b = Normalize-ComparablePath -FilePath $RightPath
    if ([string]::Compare($a, $b, [System.StringComparison]::Ordinal) -le 0) {
        return "$a||$b"
    }
    return "$b||$a"
}

function Import-ReviewStore {
    param([string]$JsonPath)

    $entries = New-Object System.Collections.Generic.List[object]
    $seenKeys = @{}

    if (Test-Path -LiteralPath $JsonPath) {
        try {
            $raw = [System.IO.File]::ReadAllText($JsonPath, [System.Text.Encoding]::UTF8)
            if (-not [string]::IsNullOrWhiteSpace($raw)) {
                $parsed = $raw | ConvertFrom-Json -ErrorAction Stop
                foreach ($item in @($parsed)) {
                    if ($null -eq $item) { continue }
                    $leftVal = if ($item.PSObject.Properties.Name -contains "Left") { [string]$item.Left } else { "" }
                    $rightVal = if ($item.PSObject.Properties.Name -contains "Right") { [string]$item.Right } else { "" }
                    if ([string]::IsNullOrWhiteSpace($leftVal) -or [string]::IsNullOrWhiteSpace($rightVal)) {
                        continue
                    }
                    $key = Get-PairKey -LeftPath $leftVal -RightPath $rightVal
                    if (-not $seenKeys.ContainsKey($key)) {
                        $seenKeys[$key] = $true
                        $reasonVal = if ($item.PSObject.Properties.Name -contains "Reason" -and -not [string]::IsNullOrWhiteSpace([string]$item.Reason)) { [string]$item.Reason } else { "auto_keep_doc" }
                        $savedVal = if ($item.PSObject.Properties.Name -contains "SavedAt") { [string]$item.SavedAt } else { "" }
                        $entries.Add([PSCustomObject]@{
                            Left    = [System.IO.Path]::GetFullPath($leftVal)
                            Right   = [System.IO.Path]::GetFullPath($rightVal)
                            Reason  = $reasonVal
                            SavedAt = $savedVal
                        })
                    }
                }
            }
        }
        catch {
            Write-Warning "[ERROR] Could not read review store '$JsonPath': $($_.Exception.Message)"
        }
    }

    return [PSCustomObject]@{
        Path     = $JsonPath
        Entries  = $entries
        SeenKeys = $seenKeys
    }
}

function Import-CheckedStore {
    param([string]$JsonPath)

    $entries = New-Object System.Collections.Generic.List[object]
    $seenKeys = @{}
    $checkedFiles = @{}

    if (Test-Path -LiteralPath $JsonPath) {
        try {
            $raw = [System.IO.File]::ReadAllText($JsonPath, [System.Text.Encoding]::UTF8)
            if (-not [string]::IsNullOrWhiteSpace($raw)) {
                $parsed = $raw | ConvertFrom-Json -ErrorAction Stop
                foreach ($item in @($parsed)) {
                    if ($null -eq $item) { continue }
                    $leftVal = if ($item.PSObject.Properties.Name -contains "Left") { [string]$item.Left } else { "" }
                    $rightVal = if ($item.PSObject.Properties.Name -contains "Right") { [string]$item.Right } else { "" }
                    if ([string]::IsNullOrWhiteSpace($leftVal) -or [string]::IsNullOrWhiteSpace($rightVal)) {
                        continue
                    }
                    $normLeft = Normalize-ComparablePath -FilePath $leftVal
                    $normRight = Normalize-ComparablePath -FilePath $rightVal
                    $key = Get-PairKey -LeftPath $leftVal -RightPath $rightVal
                    if (-not $seenKeys.ContainsKey($key)) {
                        $seenKeys[$key] = $true
                        $checkedFiles[$normLeft] = $true
                        $checkedFiles[$normRight] = $true
                        $reasonVal = if ($item.PSObject.Properties.Name -contains "Reason" -and -not [string]::IsNullOrWhiteSpace([string]$item.Reason)) { [string]$item.Reason } else { "ui_keep_both" }
                        $savedVal = if ($item.PSObject.Properties.Name -contains "SavedAt") { [string]$item.SavedAt } else { "" }
                        $entries.Add([PSCustomObject]@{
                            Left    = [System.IO.Path]::GetFullPath($leftVal)
                            Right   = [System.IO.Path]::GetFullPath($rightVal)
                            Reason  = $reasonVal
                            SavedAt = $savedVal
                        })
                    }
                }
            }
        }
        catch {
            Write-Warning "[ERROR] Could not read checked store '$JsonPath': $($_.Exception.Message)"
        }
    }

    return [PSCustomObject]@{
        Path         = $JsonPath
        Entries      = $entries
        SeenKeys     = $seenKeys
        CheckedFiles = $checkedFiles
    }
}

function Save-ReviewStore {
    param($Store)
    if ($null -eq $Store) { return }

    $parentDir = [System.IO.Path]::GetDirectoryName($Store.Path)
    if (-not [string]::IsNullOrWhiteSpace($parentDir) -and -not (Test-Path -LiteralPath $parentDir)) {
        [System.IO.Directory]::CreateDirectory($parentDir) | Out-Null
    }

    $cleanList = @()
    foreach ($e in $Store.Entries) {
        if ($null -eq $e) { continue }
        $cleanList += [PSCustomObject]@{
            Left    = [string]$e.Left
            Right   = [string]$e.Right
            Reason  = [string]$e.Reason
            SavedAt = [string]$e.SavedAt
        }
    }

    $jsonText = ConvertTo-Json -InputObject @($cleanList) -Depth 4
    if ([string]::IsNullOrWhiteSpace($jsonText)) {
        $jsonText = "[]"
    }
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)

    for ($attempt = 1; $attempt -le 5; $attempt++) {
        try {
            [System.IO.File]::WriteAllText($Store.Path, $jsonText, $utf8NoBom)
            return
        }
        catch [System.IO.IOException] {
            if ($attempt -eq 5) {
                Write-Warning "[ERROR] Could not write '$($Store.Path)' after $attempt attempts (file in use): $($_.Exception.Message)"
                return
            }
            Start-Sleep -Milliseconds (150 * $attempt)
        }
        catch {
            Write-Warning "[ERROR] Could not write '$($Store.Path)': $($_.Exception.Message)"
            return
        }
    }
}

function Add-KeptPairToStore {
    param(
        $Store,
        [string]$LeftPath,
        [string]$RightPath,
        [string]$Reason
    )
    $key = Get-PairKey -LeftPath $LeftPath -RightPath $RightPath
    if ($Store.SeenKeys.ContainsKey($key)) {
        return $false
    }
    $Store.SeenKeys[$key] = $true
    $entry = [PSCustomObject]@{
        Left    = [System.IO.Path]::GetFullPath($LeftPath)
        Right   = [System.IO.Path]::GetFullPath($RightPath)
        Reason  = $Reason
        SavedAt = (Get-Date).ToString("o")
    }
    $Store.Entries.Add($entry)
    Save-ReviewStore -Store $Store
    return $true
}

function Add-CheckedPairToStore {
    param(
        $Store,
        [string]$LeftPath,
        [string]$RightPath,
        [string]$Reason = "ui_keep_both"
    )
    $key = Get-PairKey -LeftPath $LeftPath -RightPath $RightPath
    $normLeft = Normalize-ComparablePath -FilePath $LeftPath
    $normRight = Normalize-ComparablePath -FilePath $RightPath
    $Store.CheckedFiles[$normLeft] = $true
    $Store.CheckedFiles[$normRight] = $true

    if ($Store.SeenKeys.ContainsKey($key)) {
        Save-ReviewStore -Store $Store
        return $false
    }
    $Store.SeenKeys[$key] = $true
    $entry = [PSCustomObject]@{
        Left    = [System.IO.Path]::GetFullPath($LeftPath)
        Right   = [System.IO.Path]::GetFullPath($RightPath)
        Reason  = $Reason
        SavedAt = (Get-Date).ToString("o")
    }
    $Store.Entries.Add($entry)
    Save-ReviewStore -Store $Store
    return $true
}

function Test-PairAlreadyChecked {
    param(
        $CheckedStore,
        [string]$LeftPath,
        [string]$RightPath
    )
    if ($null -eq $CheckedStore) { return $false }
    $key = Get-PairKey -LeftPath $LeftPath -RightPath $RightPath
    if ($CheckedStore.SeenKeys.ContainsKey($key)) {
        return $true
    }
    $normLeft = Normalize-ComparablePath -FilePath $LeftPath
    $normRight = Normalize-ComparablePath -FilePath $RightPath
    if ($CheckedStore.CheckedFiles.ContainsKey($normLeft) -or $CheckedStore.CheckedFiles.ContainsKey($normRight)) {
        return $true
    }
    return $false
}

function Import-ScanCache {
    param([string]$CachePath)

    $dirs = @{}
    $files = @{}
    $filesByDir = @{}

    if (Test-Path -LiteralPath $CachePath) {
        try {
            $raw = [System.IO.File]::ReadAllText($CachePath, [System.Text.Encoding]::UTF8)
            if (-not [string]::IsNullOrWhiteSpace($raw)) {
                $parsed = $raw | ConvertFrom-Json -ErrorAction Stop
                if ($null -ne $parsed.Dirs) {
                    foreach ($prop in $parsed.Dirs.PSObject.Properties) {
                        if ($null -ne $prop.Value) {
                            $dirs[$prop.Name.ToLowerInvariant()] = [long]$prop.Value
                        }
                    }
                }
                if ($null -ne $parsed.Files) {
                    foreach ($prop in $parsed.Files.PSObject.Properties) {
                        $fVal = $prop.Value
                        if ($null -eq $fVal) { continue }
                        $fullPath = [string]$fVal.Path
                        $fileKey = $prop.Name.ToLowerInvariant()
                        $parentDir = [System.IO.Path]::GetDirectoryName($fullPath)
                        $dirKey = if (-not [string]::IsNullOrEmpty($parentDir)) { $parentDir.ToLowerInvariant() } else { "" }
                        $rawUtc = if ($null -ne $fVal.LastWriteUtc) { [long]$fVal.LastWriteUtc } else { 0L }
                        $safeUtc = if ($rawUtc -gt 0L) { $rawUtc } else { ([datetime]::UtcNow).ToFileTimeUtc() }

                        $entry = [PSCustomObject]@{
                            Path         = $fullPath
                            FileKey      = $fileKey
                            DirKey       = $dirKey
                            Length       = if ($null -ne $fVal.Length) { [long]$fVal.Length } else { 0L }
                            LastWriteUtc = $safeUtc
                            Blacklisted  = [bool]$fVal.Blacklisted
                            GroupKey     = [string]$fVal.GroupKey
                            LastWrite    = [datetime]::FromFileTimeUtc($safeUtc).ToLocalTime()
                        }

                        $files[$fileKey] = $entry

                        if (-not [string]::IsNullOrEmpty($dirKey)) {
                            if (-not $filesByDir.ContainsKey($dirKey)) {
                                $filesByDir[$dirKey] = New-Object System.Collections.Generic.List[object]
                            }
                            [void]$filesByDir[$dirKey].Add($entry)
                        }
                    }
                }
            }
        }
        catch {
            Write-Warning "[ERROR] Could not read scan cache '$CachePath': $($_.Exception.Message)"
        }
    }

    return [PSCustomObject]@{
        Path       = $CachePath
        Dirs       = $dirs
        Files      = $files
        FilesByDir = $filesByDir
        Dirty      = $false
    }
}

function Add-OrUpdateCacheEntry {
    param(
        $Cache,
        [string]$FileKey,
        [string]$DirKey,
        [string]$FullPath,
        [long]$Length,
        [long]$LastWriteUtc,
        [bool]$Blacklisted,
        [string]$GroupKey,
        [datetime]$LastWriteLocal
    )

    $entry = [PSCustomObject]@{
        Path         = $FullPath
        FileKey      = $FileKey
        DirKey       = $DirKey
        Length       = $Length
        LastWriteUtc = $LastWriteUtc
        Blacklisted  = $Blacklisted
        GroupKey     = $GroupKey
        LastWrite    = $LastWriteLocal
    }

    $Cache.Files[$FileKey] = $entry

    if (-not [string]::IsNullOrEmpty($DirKey)) {
        if (-not $Cache.FilesByDir.ContainsKey($DirKey)) {
            $Cache.FilesByDir[$DirKey] = New-Object System.Collections.Generic.List[object]
        }
        $list = $Cache.FilesByDir[$DirKey]
        $replaced = $false
        for ($i = 0; $i -lt $list.Count; $i++) {
            if ($list[$i].FileKey -eq $FileKey) {
                $list[$i] = $entry
                $replaced = $true
                break
            }
        }
        if (-not $replaced) {
            [void]$list.Add($entry)
        }
    }

    $Cache.Dirty = $true
}

function Save-ScanCache {
    param($Cache)
    if ($null -eq $Cache -or -not $Cache.Dirty) { return }

    $dirsObj = @{}
    foreach ($kv in $Cache.Dirs.GetEnumerator()) {
        $dirsObj[$kv.Key] = [long]$kv.Value
    }

    $filesObj = @{}
    foreach ($kv in $Cache.Files.GetEnumerator()) {
        $f = $kv.Value
        $filesObj[$kv.Key] = @{
            Path         = $f.Path
            Length       = [long]$f.Length
            LastWriteUtc = [long]$f.LastWriteUtc
            Blacklisted  = [bool]$f.Blacklisted
            GroupKey     = $f.GroupKey
        }
    }

    $payload = [PSCustomObject]@{
        Dirs  = $dirsObj
        Files = $filesObj
    }

    $jsonText = $payload | ConvertTo-Json -Depth 5
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)

    for ($attempt = 1; $attempt -le 5; $attempt++) {
        try {
            [System.IO.File]::WriteAllText($Cache.Path, $jsonText, $utf8NoBom)
            $Cache.Dirty = $false
            return
        }
        catch [System.IO.IOException] {
            if ($attempt -eq 5) { return }
            Start-Sleep -Milliseconds (150 * $attempt)
        }
        catch {
            return
        }
    }
}

function Test-ExcludedExt {
    param([string]$Path)
    $ext = [System.IO.Path]::GetExtension($Path).ToLowerInvariant()
    return ($ExcludedExts -contains $ext)
}

function Test-ExcludedDirName {
    param([string]$DirName)
    if ([string]::IsNullOrEmpty($DirName)) { return $false }
    $low = $DirName.ToLowerInvariant()
    return (
        $low.Contains("aircracker") -or
        $low.Contains("aircrack") -or
        $low.Contains("basketball") -or
        $low.Contains("riko_project") -or
        $low.Contains("gpt-sovits") -or
        $TorWordRegex.IsMatch($DirName) -or
        $BasketballVRegex.IsMatch($DirName)
    )
}

function Test-InExcludedFolder {
    param([string]$FullPath)
    try {
        $resolved = [System.IO.Path]::GetFullPath($FullPath)
        $parent = Split-Path -Path $resolved -Parent
        while (-not [string]::IsNullOrEmpty($parent)) {
            $leaf = Split-Path -Path $parent -Leaf
            if ([string]::IsNullOrEmpty($leaf)) { break }
            if (Test-ExcludedDirName -DirName $leaf) { return $true }
            $parent = Split-Path -Path $parent -Parent
        }
    }
    catch { }
    return $false
}

function Test-Blacklisted {
    param([string]$FullPath)
    if ((Test-ExcludedExt -Path $FullPath) -or (Test-InExcludedFolder -FullPath $FullPath)) {
        return $true
    }
    $name = [System.IO.Path]::GetFileName($FullPath)
    $haystack = "$name $FullPath".ToLowerInvariant()
    foreach ($kw in $BlacklistKeywords) {
        if ($haystack.Contains($kw)) { return $true }
    }
    return $TorWordRegex.IsMatch($haystack)
}

function Get-NormalizedStem {
    param([string]$Stem)
    $cleaned = $CopySuffixRegex.Replace($Stem, "").Trim()
    if ([string]::IsNullOrWhiteSpace($cleaned)) { return $Stem.ToLowerInvariant() }
    return $cleaned.ToLowerInvariant()
}

function Test-AutoKeepDoc {
    param([string]$FullPath)
    $stem = [System.IO.Path]::GetFileNameWithoutExtension($FullPath)
    $base = Get-NormalizedStem -Stem $stem
    if ($AutoKeepStems -contains $base) { return $true }
    foreach ($k in $AutoKeepStems) {
        if ($base.StartsWith("${k}_") -or $base.StartsWith("${k}-")) { return $true }
    }
    return $false
}

function Test-PhotoFile {
    param([string]$FullPath)
    $ext = [System.IO.Path]::GetExtension($FullPath).ToLowerInvariant()
    return ($ImageExts -contains $ext)
}

function Test-ParenCopyIndicator {
    param([string]$InnerText)
    if ([string]::IsNullOrWhiteSpace($InnerText)) { return $false }
    $trimmed = $InnerText.Trim()
    $low = $trimmed.ToLowerInvariant()

    if ($IgnoreParenTags -contains $low) {
        return $false
    }

    $numVal = 0
    if ([int]::TryParse($trimmed, [ref]$numVal)) {
        return $true
    }

    if ($CopyWordRegex.IsMatch($low)) {
        return $true
    }

    return $false
}

function Get-CopySuffixCount {
    param([string]$FullPath)
    $stem = [System.IO.Path]::GetFileNameWithoutExtension($FullPath)
    $count = 0

    foreach ($m in $ParenGroupRegex.Matches($stem)) {
        if (Test-ParenCopyIndicator -InnerText $m.Groups[1].Value) {
            $count++
        }
    }

    return $count
}

function Get-PathDepth {
    param([string]$FullPath)
    $resolved = [System.IO.Path]::GetFullPath($FullPath)
    $root = [System.IO.Path]::GetPathRoot($resolved)
    $trimmed = $resolved.Substring($root.Length).Trim("\","/")
    if ([string]::IsNullOrEmpty($trimmed)) { return 1 }
    return ($trimmed.Split(@('\', '/'), [System.StringSplitOptions]::RemoveEmptyEntries).Count + 1)
}

function Test-NestedInDownloads {
    param([string]$FullPath, [string]$DownloadsDir)
    try {
        $fullResolved = [System.IO.Path]::GetFullPath($FullPath)
        $dlResolved = [System.IO.Path]::GetFullPath($DownloadsDir).TrimEnd('\', '/') + '\'
        if (-not $fullResolved.StartsWith($dlResolved, [System.StringComparison]::OrdinalIgnoreCase)) {
            return $true
        }
        $rel = $fullResolved.Substring($dlResolved.Length)
        $parts = $rel.Split(@('\', '/'), [System.StringSplitOptions]::RemoveEmptyEntries)
        return ($parts.Count -gt 1)
    }
    catch {
        return $true
    }
}

function Test-HasSetupKeyword {
    param([string]$FullPath)
    $name = [System.IO.Path]::GetFileName($FullPath)
    return ("$name $FullPath".ToLowerInvariant().Contains("setup"))
}

function Move-ToBin {
    param([string]$FullPath)
    $resolved = [System.IO.Path]::GetFullPath($FullPath)
    [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile(
        $resolved,
        [Microsoft.VisualBasic.FileIO.UIOption]::OnlyErrorDialogs,
        [Microsoft.VisualBasic.FileIO.RecycleOption]::SendToRecycleBin
    )
}

function Invoke-AutoBinOldDownloadsExe {
    param([string]$DownloadsDir)
    if (-not (Test-Path -LiteralPath $DownloadsDir)) { return 0 }

    $cutoff = (Get-Date).AddSeconds(-$OneDaySeconds)
    $trashed = 0

    $stack = New-Object System.Collections.Stack
    $stack.Push($DownloadsDir)

    while ($stack.Count -gt 0) {
        $currentDir = $stack.Pop()
        try {
            foreach ($subDir in [System.IO.Directory]::GetDirectories($currentDir)) {
                $leaf = [System.IO.Path]::GetFileName($subDir)
                if (-not (Test-ExcludedDirName -DirName $leaf)) {
                    $stack.Push($subDir)
                }
            }
            foreach ($file in [System.IO.Directory]::GetFiles($currentDir)) {
                $ext = [System.IO.Path]::GetExtension($file).ToLowerInvariant()
                if ($ext -ne ".exe") { continue }
                if (Test-Blacklisted -FullPath $file) { continue }

                $info = New-Object System.IO.FileInfo($file)
                if ($info.LastWriteTime -ge $cutoff) { continue }

                $nested = Test-NestedInDownloads -FullPath $file -DownloadsDir $DownloadsDir
                if ((-not $nested) -or (Test-HasSetupKeyword -FullPath $file)) {
                    Move-ToBin -FullPath $file
                    $trashed++
                    $reason = if ($nested) { "NESTED SETUP .EXE" } else { "TOP-LEVEL .EXE" }
                    Write-Host "[SENT TO BIN - $reason] $file"
                }
            }
        }
        catch {
            Write-Warning "[ERROR] Could not process folder or .exe in ${currentDir}: $($_.Exception.Message)"
        }
    }

    return $trashed
}

function Get-DuplicatePairs {
    param(
        [string[]]$TargetFolders,
        $ReviewStore,
        $CheckedStore,
        $ScanCache
    )
    $grouped = @{}
    $skippedBlacklisted = 0
    $skippedReviewed = 0
    $scannedFiles = 0
    $cachedFilesUsed = 0
    $visitedFileKeys = @{}
    $visitedDirKeys = @{}
    $queuedFiles = @{}
    $pairs = New-Object System.Collections.Generic.List[object]

    foreach ($folder in $TargetFolders) {
        if (-not (Test-Path -LiteralPath $folder)) { continue }

        $stack = New-Object System.Collections.Stack
        $stack.Push($folder)

        while ($stack.Count -gt 0) {
            $currentDir = $stack.Pop()
            try {
                $dirFull = [System.IO.Path]::GetFullPath($currentDir)
                $dirKey = $dirFull.ToLowerInvariant()
                $visitedDirKeys[$dirKey] = $true

                $dirInfo = New-Object System.IO.DirectoryInfo($dirFull)
                $dirWriteUtc = [long]$dirInfo.LastWriteTimeUtc.ToFileTimeUtc()
                $cachedDirWriteUtc = -1L
                if ($ScanCache.Dirs.ContainsKey($dirKey) -and $null -ne $ScanCache.Dirs[$dirKey]) {
                    $cachedDirWriteUtc = [long]$ScanCache.Dirs[$dirKey]
                }
                $dirUnchanged = ($cachedDirWriteUtc -eq $dirWriteUtc)

                foreach ($subDir in [System.IO.Directory]::GetDirectories($dirFull)) {
                    $leaf = [System.IO.Path]::GetFileName($subDir)
                    if (-not (Test-ExcludedDirName -DirName $leaf)) {
                        $stack.Push($subDir)
                    }
                }

                $diskFiles = New-Object System.Collections.Generic.List[string]
                foreach ($dfPath in [System.IO.Directory]::GetFiles($dirFull)) {
                    [void]$diskFiles.Add([string]$dfPath)
                }

                $cachedList = New-Object System.Collections.Generic.List[object]
                if ($ScanCache.FilesByDir.ContainsKey($dirKey)) {
                    foreach ($item in $ScanCache.FilesByDir[$dirKey]) {
                        if ($null -ne $item) {
                            [void]$cachedList.Add($item)
                        }
                    }
                }

                if ($dirUnchanged -and ($cachedList.Count -gt 0) -and ($cachedList.Count -eq $diskFiles.Count)) {
                    $nameSet = @{}
                    $allPresent = $true
                    foreach ($df in $diskFiles) {
                        $nameSet[$df.ToLowerInvariant()] = $true
                    }
                    foreach ($cf in $cachedList) {
                        if (-not $nameSet.ContainsKey([string]$cf.FileKey)) {
                            $allPresent = $false
                            break
                        }
                    }

                    if ($allPresent) {
                        foreach ($cf in $cachedList) {
                            $visitedFileKeys[[string]$cf.FileKey] = $true
                            $cachedFilesUsed++

                            if ([bool]$cf.Blacklisted) {
                                $skippedBlacklisted++
                                continue
                            }

                            $gKey = [string]$cf.GroupKey
                            if (-not $grouped.ContainsKey($gKey)) {
                                $grouped[$gKey] = New-Object System.Collections.Generic.List[object]
                            }
                            $grouped[$gKey].Add([PSCustomObject]@{
                                Path          = [string]$cf.Path
                                LastWriteTime = [datetime]$cf.LastWrite
                            })
                        }
                        continue
                    }
                }

                foreach ($file in $diskFiles) {
                    $fileFull = [System.IO.Path]::GetFullPath($file)
                    $fileKey = $fileFull.ToLowerInvariant()
                    $visitedFileKeys[$fileKey] = $true

                    if ($ScanCache.Files.ContainsKey($fileKey)) {
                        $existing = $ScanCache.Files[$fileKey]
                        if ($dirUnchanged) {
                            $cachedFilesUsed++
                            if ([bool]$existing.Blacklisted) {
                                $skippedBlacklisted++
                                continue
                            }
                            $gKey = [string]$existing.GroupKey
                            if (-not $grouped.ContainsKey($gKey)) {
                                $grouped[$gKey] = New-Object System.Collections.Generic.List[object]
                            }
                            $grouped[$gKey].Add([PSCustomObject]@{
                                Path          = [string]$existing.Path
                                LastWriteTime = [datetime]$existing.LastWrite
                            })
                            continue
                        }

                        $fInfo = New-Object System.IO.FileInfo($fileFull)
                        $fLen = [long]$fInfo.Length
                        $fWriteUtc = [long]$fInfo.LastWriteTimeUtc.ToFileTimeUtc()

                        if ([long]$existing.Length -eq $fLen -and [long]$existing.LastWriteUtc -eq $fWriteUtc) {
                            $cachedFilesUsed++
                            if ([bool]$existing.Blacklisted) {
                                $skippedBlacklisted++
                                continue
                            }
                            $gKey = [string]$existing.GroupKey
                            if (-not $grouped.ContainsKey($gKey)) {
                                $grouped[$gKey] = New-Object System.Collections.Generic.List[object]
                            }
                            $grouped[$gKey].Add([PSCustomObject]@{
                                Path          = [string]$existing.Path
                                LastWriteTime = [datetime]$fInfo.LastWriteTime
                            })
                            continue
                        }
                    }

                    $fInfo = New-Object System.IO.FileInfo($fileFull)
                    $fLen = [long]$fInfo.Length
                    $fWriteUtc = [long]$fInfo.LastWriteTimeUtc.ToFileTimeUtc()

                    $scannedFiles++
                    if ($scannedFiles % 1000 -eq 0) {
                        Write-Host "Scanned $scannedFiles new/changed files..."
                    }

                    $isBlacklisted = Test-Blacklisted -FullPath $fileFull
                    $stem = [System.IO.Path]::GetFileNameWithoutExtension($fileFull)
                    $ext = [System.IO.Path]::GetExtension($fileFull).ToLowerInvariant()
                    $normStem = Get-NormalizedStem -Stem $stem
                    $groupKey = "$normStem|$ext"

                    Add-OrUpdateCacheEntry `
                        -Cache $ScanCache `
                        -FileKey $fileKey `
                        -DirKey $dirKey `
                        -FullPath $fileFull `
                        -Length $fLen `
                        -LastWriteUtc $fWriteUtc `
                        -Blacklisted $isBlacklisted `
                        -GroupKey $groupKey `
                        -LastWriteLocal $fInfo.LastWriteTime

                    if ($isBlacklisted) {
                        $skippedBlacklisted++
                        continue
                    }

                    if (-not $grouped.ContainsKey($groupKey)) {
                        $grouped[$groupKey] = New-Object System.Collections.Generic.List[object]
                    }
                    $grouped[$groupKey].Add([PSCustomObject]@{
                        Path          = $fileFull
                        LastWriteTime = $fInfo.LastWriteTime
                    })
                }

                if (-not $ScanCache.Dirs.ContainsKey($dirKey) -or ([long]$ScanCache.Dirs[$dirKey] -ne $dirWriteUtc)) {
                    $ScanCache.Dirs[$dirKey] = $dirWriteUtc
                    $ScanCache.Dirty = $true
                }
            }
            catch {
                Write-Warning "[ERROR] Scanning ${currentDir}: $($_.Exception.Message)"
            }
        }
    }

    $staleFiles = New-Object System.Collections.Generic.List[string]
    foreach ($k in $ScanCache.Files.Keys) {
        if (-not $visitedFileKeys.ContainsKey($k)) {
            [void]$staleFiles.Add([string]$k)
        }
    }
    foreach ($sf in $staleFiles) {
        $removed = $ScanCache.Files[$sf]
        [void]$ScanCache.Files.Remove($sf)
        if ($removed -and $ScanCache.FilesByDir.ContainsKey($removed.DirKey)) {
            $dirList = $ScanCache.FilesByDir[$removed.DirKey]
            for ($i = $dirList.Count - 1; $i -ge 0; $i--) {
                if ($dirList[$i].FileKey -eq $sf) {
                    $dirList.RemoveAt($i)
                }
            }
        }
        $ScanCache.Dirty = $true
    }

    $staleDirs = New-Object System.Collections.Generic.List[string]
    foreach ($k in $ScanCache.Dirs.Keys) {
        if (-not $visitedDirKeys.ContainsKey($k)) {
            [void]$staleDirs.Add([string]$k)
        }
    }
    foreach ($sd in $staleDirs) {
        [void]$ScanCache.Dirs.Remove($sd)
        [void]$ScanCache.FilesByDir.Remove($sd)
        $ScanCache.Dirty = $true
    }

    Save-ScanCache -Cache $ScanCache

    Write-Host "Finished scanning ($scannedFiles scanned, $cachedFilesUsed from cache)."
    if ($skippedBlacklisted -gt 0) {
        Write-Host "Skipped $skippedBlacklisted blacklisted/excluded file(s)."
    }

    foreach ($fileGroup in $grouped.Values) {
        if ($fileGroup.Count -lt 2) { continue }

        $sorted = New-Object System.Collections.Generic.List[object]
        foreach ($entry in ($fileGroup | Sort-Object -Property LastWriteTime -Descending)) {
            [void]$sorted.Add($entry)
        }

        $base = [string]$sorted[0].Path
        $baseKey = Normalize-ComparablePath -FilePath $base
        if ($queuedFiles.ContainsKey($baseKey)) { continue }

        for ($i = 1; $i -lt $sorted.Count; $i++) {
            $left = $base
            $right = [string]$sorted[$i].Path
            $rightKey = Normalize-ComparablePath -FilePath $right
            if ($queuedFiles.ContainsKey($rightKey)) { continue }

            $pairKey = Get-PairKey -LeftPath $left -RightPath $right
            $alreadyChecked = Test-PairAlreadyChecked -CheckedStore $CheckedStore -LeftPath $left -RightPath $right
            if ($ReviewStore.SeenKeys.ContainsKey($pairKey) -or $alreadyChecked) {
                $skippedReviewed++
                break
            }

            $queuedFiles[$baseKey] = $true
            $queuedFiles[$rightKey] = $true
            $pairs.Add([PSCustomObject]@{
                Left  = $left
                Right = $right
            })
            break
        }
    }

    if ($skippedReviewed -gt 0) {
        Write-Host "Skipped $skippedReviewed already-recorded pair(s) from review.json / checked.json."
    }

    return $pairs
}

function Invoke-AutoPrunePairs {
    param(
        [System.Collections.Generic.List[object]]$Pairs,
        $ReviewStore
    )

    $remainingForUi = New-Object System.Collections.Generic.List[object]
    $trashedCount = 0
    $keptBothDocs = 0

    foreach ($pair in $Pairs) {
        $left = [string]$pair.Left
        $right = [string]$pair.Right

        if (-not ((Test-Path -LiteralPath $left) -and (Test-Path -LiteralPath $right))) {
            continue
        }

        if ((Test-AutoKeepDoc -FullPath $left) -or (Test-AutoKeepDoc -FullPath $right)) {
            $keptBothDocs++
            [void](Add-KeptPairToStore -Store $ReviewStore -LeftPath $left -RightPath $right -Reason "auto_keep_doc")
            Write-Host "[AUTO-KEPT BOTH - DOC] $left | $right"
            continue
        }

        $leftSuffixCount = Get-CopySuffixCount -FullPath $left
        $rightSuffixCount = Get-CopySuffixCount -FullPath $right

        if ($leftSuffixCount -ge 1 -and $rightSuffixCount -ge 1 -and ([Math]::Max($leftSuffixCount, $rightSuffixCount) -ge 2)) {
            try {
                Move-ToBin -FullPath $left
                $trashedCount++
                Write-Host "[SENT TO BIN - CLONE OF CLONE] $left"
            }
            catch {
                Write-Warning "[ERROR] Could not send $left to bin: $($_.Exception.Message)"
            }

            try {
                Move-ToBin -FullPath $right
                $trashedCount++
                Write-Host "[SENT TO BIN - CLONE OF CLONE] $right"
            }
            catch {
                Write-Warning "[ERROR] Could not send $right to bin: $($_.Exception.Message)"
            }
            continue
        }

        $leftClone = ($leftSuffixCount -ge 1)
        $rightClone = ($rightSuffixCount -ge 1)

        if ($leftClone -ne $rightClone) {
            $cloneFile = if ($leftClone) { $left } else { $right }
            $cleanFile = if ($leftClone) { $right } else { $left }
            try {
                Move-ToBin -FullPath $cloneFile
                $trashedCount++
                Write-Host "[SENT TO BIN - CLONE] $cloneFile | Kept clean: $cleanFile"
                continue
            }
            catch {
                Write-Warning "[ERROR] Could not send $cloneFile to bin: $($_.Exception.Message)"
            }
        }

        $leftDepth = Get-PathDepth -FullPath $left
        $rightDepth = Get-PathDepth -FullPath $right

        if ($leftDepth -gt $rightDepth -and (Test-PhotoFile -FullPath $right)) {
            try {
                Move-ToBin -FullPath $right
                $trashedCount++
                Write-Host "[SENT TO BIN - HIGHER PHOTO] $right (depth $rightDepth) | Kept deeper: $left (depth $leftDepth)"
                continue
            }
            catch {
                Write-Warning "[ERROR] Could not send $right to bin: $($_.Exception.Message)"
            }
        }
        elseif ($rightDepth -gt $leftDepth -and (Test-PhotoFile -FullPath $left)) {
            try {
                Move-ToBin -FullPath $left
                $trashedCount++
                Write-Host "[SENT TO BIN - HIGHER PHOTO] $left (depth $leftDepth) | Kept deeper: $right (depth $rightDepth)"
                continue
            }
            catch {
                Write-Warning "[ERROR] Could not send $left to bin: $($_.Exception.Message)"
            }
        }

        $remainingForUi.Add($pair)
    }

    if ($keptBothDocs -gt 0) {
        Write-Host "Auto-kept both files for $keptBothDocs README/license/author pair(s) (saved to review.json)."
    }

    return [PSCustomObject]@{
        RemainingForUi = $remainingForUi
        TrashedCount   = $trashedCount
    }
}

function Convert-HexColorToDrawingColor {
    param(
        [string]$Hex,
        [System.Drawing.Color]$Fallback
    )
    if ([string]::IsNullOrWhiteSpace($Hex)) { return $Fallback }
    $clean = $Hex.Trim().TrimStart('#')
    if ($clean.Length -eq 8) {
        $r = [Convert]::ToInt32($clean.Substring(0, 2), 16)
        $g = [Convert]::ToInt32($clean.Substring(2, 2), 16)
        $b = [Convert]::ToInt32($clean.Substring(4, 2), 16)
        $a = [Convert]::ToInt32($clean.Substring(6, 2), 16)
        $drawAlpha = [Math]::Max(55, $a)
        return [System.Drawing.Color]::FromArgb($drawAlpha, $r, $g, $b)
    }
    elseif ($clean.Length -eq 6) {
        $r = [Convert]::ToInt32($clean.Substring(0, 2), 16)
        $g = [Convert]::ToInt32($clean.Substring(2, 2), 16)
        $b = [Convert]::ToInt32($clean.Substring(4, 2), 16)
        return [System.Drawing.Color]::FromArgb(185, $r, $g, $b)
    }
    return $Fallback
}

function New-WebpPreviewBitmap {
    param([string]$FilePath)
    if ([string]::IsNullOrWhiteSpace($FilePath) -or -not (Test-Path -LiteralPath $FilePath)) {
        return $null
    }

    try {
        $uri = New-Object System.Uri($FilePath)
        $decoder = [System.Windows.Media.Imaging.BitmapDecoder]::Create(
            $uri,
            [System.Windows.Media.Imaging.BitmapCreateOptions]::PreservePixelFormat,
            [System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad
        )
        if ($null -eq $decoder -or $decoder.Frames.Count -eq 0) {
            return $null
        }

        $frame = $decoder.Frames[0]
        $converted = New-Object System.Windows.Media.Imaging.FormatConvertedBitmap
        $converted.BeginInit()
        $converted.Source = $frame
        $converted.DestinationFormat = [System.Windows.Media.PixelFormats]::Bgra32
        $converted.EndInit()
        $converted.Freeze()

        $w = [int]$converted.PixelWidth
        $h = [int]$converted.PixelHeight
        if ($w -le 0 -or $h -le 0) {
            return $null
        }

        $bmp = New-Object System.Drawing.Bitmap($w, $h, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
        $rect = New-Object System.Drawing.Rectangle(0, 0, $w, $h)
        $bmpData = $bmp.LockBits($rect, [System.Drawing.Imaging.ImageLockMode]::WriteOnly, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
        try {
            $stride = $bmpData.Stride
            $converted.CopyPixels(
                [System.Windows.Int32Rect]::new(0, 0, $w, $h),
                $bmpData.Scan0,
                ($stride * $h),
                $stride
            )
        }
        finally {
            $bmp.UnlockBits($bmpData)
        }

        return $bmp
    }
    catch {
        return $null
    }
}

function New-VideoPreviewBitmap {
    param(
        [string]$FilePath,
        [int]$MaxWidth = 640,
        [int]$MaxHeight = 420
    )
    if ([string]::IsNullOrWhiteSpace($FilePath) -or -not (Test-Path -LiteralPath $FilePath)) {
        return $null
    }

    $player = $null
    try {
        $player = New-Object System.Windows.Media.MediaPlayer
        $player.Volume = 0.0
        $player.IsMuted = $true
        $player.ScrubbingEnabled = $true

        $uri = New-Object System.Uri($FilePath)
        $player.Open($uri)

        $deadline = [DateTime]::UtcNow.AddSeconds(4)
        while ([DateTime]::UtcNow -lt $deadline) {
            [System.Windows.Forms.Application]::DoEvents()
            if ($player.NaturalVideoWidth -gt 0 -and $player.NaturalVideoHeight -gt 0) {
                break
            }
            if ($player.HasAudio -eq $false -and $player.NaturalDuration.HasTimeSpan -and $player.NaturalDuration.TimeSpan.TotalMilliseconds -gt 0) {
                break
            }
            Start-Sleep -Milliseconds 30
        }

        $vidW = [int]$player.NaturalVideoWidth
        $vidH = [int]$player.NaturalVideoHeight
        if ($vidW -le 0 -or $vidH -le 0) {
            return $null
        }

        $player.Position = [TimeSpan]::Zero
        Start-Sleep -Milliseconds 80
        [System.Windows.Forms.Application]::DoEvents()

        $scale = [Math]::Min(1.0, [Math]::Min(([double]$MaxWidth / [double]$vidW), ([double]$MaxHeight / [double]$vidH)))
        $outW = [Math]::Max(1, [int][Math]::Round($vidW * $scale))
        $outH = [Math]::Max(1, [int][Math]::Round($vidH * $scale))

        $rtb = New-Object System.Windows.Media.Imaging.RenderTargetBitmap($outW, $outH, 96, 96, [System.Windows.Media.PixelFormats]::Pbgra32)
        $dv = New-Object System.Windows.Media.DrawingVisual
        $dc = $dv.RenderOpen()
        try {
            $dc.DrawVideo($player, [System.Windows.Rect]::new(0, 0, $outW, $outH))
        }
        finally {
            $dc.Close()
        }
        $rtb.Render($dv)

        $converted = New-Object System.Windows.Media.Imaging.FormatConvertedBitmap
        $converted.BeginInit()
        $converted.Source = $rtb
        $converted.DestinationFormat = [System.Windows.Media.PixelFormats]::Bgra32
        $converted.EndInit()
        $converted.Freeze()

        $bmp = New-Object System.Drawing.Bitmap($outW, $outH, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
        $rect = New-Object System.Drawing.Rectangle(0, 0, $outW, $outH)
        $bmpData = $bmp.LockBits($rect, [System.Drawing.Imaging.ImageLockMode]::WriteOnly, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
        try {
            $stride = $bmpData.Stride
            $converted.CopyPixels(
                [System.Windows.Int32Rect]::new(0, 0, $outW, $outH),
                $bmpData.Scan0,
                ($stride * $outH),
                $stride
            )
        }
        finally {
            $bmp.UnlockBits($bmpData)
        }

        $gfx = [System.Drawing.Graphics]::FromImage($bmp)
        try {
            $gfx.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
            $badgeRect = New-Object System.Drawing.Rectangle(8, 8, 76, 22)
            $badgeBg = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(190, 12, 9, 20))
            $badgePen = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(210, 159, 103, 255), 1.0)
            $badgeFont = New-Object System.Drawing.Font("Segoe UI", 8, [System.Drawing.FontStyle]::Bold)
            $badgeText = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(243, 232, 255))
            try {
                $gfx.FillRectangle($badgeBg, $badgeRect)
                $gfx.DrawRectangle($badgePen, $badgeRect)
                $gfx.DrawString("VIDEO FILE", $badgeFont, $badgeText, 14, 12)
            }
            finally {
                $badgeBg.Dispose()
                $badgePen.Dispose()
                $badgeFont.Dispose()
                $badgeText.Dispose()
            }
        }
        finally {
            $gfx.Dispose()
        }

        return $bmp
    }
    catch {
        return $null
    }
    finally {
        if ($null -ne $player) {
            try {
                $player.Stop()
                $player.Close()
            }
            catch { }
        }
    }
}

function Read-StepWireframeSegments {
    param(
        [string]$FilePath,
        [int]$MaxSegments = 4500
    )

    $pointsById = @{}
    $polylines = New-Object System.Collections.Generic.List[object]

    $rawText = [System.IO.File]::ReadAllText($FilePath)
    $statements = $rawText.Split(';')

    foreach ($stmt in $statements) {
        $trimmed = $stmt.Trim()
        if (-not $trimmed.StartsWith("#")) { continue }
        $eqIdx = $trimmed.IndexOf('=')
        if ($eqIdx -lt 2) { continue }

        $idStr = $trimmed.Substring(1, $eqIdx - 1).Trim()
        $idVal = 0
        if (-not [int]::TryParse($idStr, [ref]$idVal)) { continue }
        $rhs = $trimmed.Substring($eqIdx + 1)

        if ($rhs.IndexOf("CARTESIAN_POINT", [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
            $mPt = $StepPointRegex.Match($rhs)
            if ($mPt.Success) {
                $pointsById[$idVal] = @(
                    [double]$mPt.Groups[1].Value,
                    [double]$mPt.Groups[2].Value,
                    [double]$mPt.Groups[3].Value
                )
            }
        }
        elseif ($rhs.IndexOf("POLYLINE", [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
            $mPoly = $StepPolylineRegex.Match($rhs)
            if ($mPoly.Success) {
                $refs = New-Object System.Collections.Generic.List[int]
                foreach ($mRef in $StepEntityRefRegex.Matches($mPoly.Groups[1].Value)) {
                    $refId = 0
                    if ([int]::TryParse($mRef.Groups[1].Value, [ref]$refId)) {
                        $refs.Add($refId)
                    }
                }
                if ($refs.Count -ge 2) {
                    $polylines.Add($refs)
                }
            }
        }
    }

    $segments = New-Object System.Collections.Generic.List[object]
    $defaultColor = [System.Drawing.Color]::FromArgb(215, 159, 103, 255)

    foreach ($poly in $polylines) {
        for ($i = 0; $i -lt ($poly.Count - 1); $i++) {
            $idA = $poly[$i]
            $idB = $poly[$i + 1]
            if ($pointsById.ContainsKey($idA) -and $pointsById.ContainsKey($idB)) {
                $segments.Add([PSCustomObject]@{
                    Start = $pointsById[$idA]
                    End   = $pointsById[$idB]
                    Color = $defaultColor
                })
                if ($segments.Count -ge $MaxSegments) { return $segments }
            }
        }
    }

    if ($segments.Count -eq 0 -and $pointsById.Count -ge 2) {
        $allPts = New-Object System.Collections.Generic.List[object]
        foreach ($ptVal in $pointsById.Values) { [void]$allPts.Add($ptVal) }
        $step = [Math]::Max(1, [int][Math]::Floor($allPts.Count / [Math]::Max(1, $MaxSegments)))
        for ($i = 0; $i -lt ($allPts.Count - 1); $i += $step) {
            $segments.Add([PSCustomObject]@{
                Start = $allPts[$i]
                End   = $allPts[$i + 1]
                Color = $defaultColor
            })
            if ($segments.Count -ge $MaxSegments) { break }
        }
    }

    return $segments
}

function Read-MeshTriangles {
    param(
        [string]$FilePath,
        [int]$MaxTriangles = 4500
    )

    $ext = [System.IO.Path]::GetExtension($FilePath).ToLowerInvariant()
    $tris = New-Object System.Collections.Generic.List[object]
    $defaultColor = [System.Drawing.Color]::FromArgb(185, 159, 103, 255)

    if ($ext -eq ".3mf") {
        $zip = $null
        try {
            $zip = [System.IO.Compression.ZipFile]::OpenRead($FilePath)
            $modelEntries = New-Object System.Collections.Generic.List[object]
            foreach ($ze in $zip.Entries) {
                $zName = $ze.FullName.ToLowerInvariant()
                if ($zName.EndsWith(".model") -or $zName.EndsWith(".3dmodel")) {
                    [void]$modelEntries.Add($ze)
                }
            }

            $palette = @{}

            foreach ($entry in $modelEntries) {
                $stream = $entry.Open()
                try {
                    $reader = New-Object System.IO.StreamReader($stream)
                    $xmlText = $reader.ReadToEnd()
                    $reader.Close()
                }
                finally {
                    $stream.Dispose()
                }

                [xml]$doc = $xmlText
                $nsmgr = New-Object System.Xml.XmlNamespaceManager($doc.NameTable)
                $nsmgr.AddNamespace("m", "http://schemas.microsoft.com/3dmanufacturing/core/2015/02")
                $nsmgr.AddNamespace("mat", "http://schemas.microsoft.com/3dmanufacturing/material/2015/02")

                foreach ($bg in $doc.SelectNodes("//mat:colorgroup", $nsmgr)) {
                    $gid = $bg.GetAttribute("id")
                    $idx = 0
                    foreach ($cNode in $bg.SelectNodes("mat:color", $nsmgr)) {
                        $cHex = $cNode.GetAttribute("color")
                        if (-not [string]::IsNullOrEmpty($gid) -and -not [string]::IsNullOrEmpty($cHex)) {
                            $palette["$gid`:$idx"] = Convert-HexColorToDrawingColor -Hex $cHex -Fallback $defaultColor
                        }
                        $idx++
                    }
                }

                foreach ($bb in $doc.SelectNodes("//mat:base", $nsmgr)) {
                    $parentGroup = $bb.ParentNode
                    $gid = if ($null -ne $parentGroup) { $parentGroup.GetAttribute("id") } else { "" }
                    $dColor = $bb.GetAttribute("displaycolor")
                    if (-not [string]::IsNullOrEmpty($gid) -and -not [string]::IsNullOrEmpty($dColor)) {
                        $palette[$gid] = Convert-HexColorToDrawingColor -Hex $dColor -Fallback $defaultColor
                    }
                }

                foreach ($obj in $doc.SelectNodes("//m:object", $nsmgr)) {
                    $objPid = $obj.GetAttribute("pid")
                    $objPIndex = $obj.GetAttribute("pindex")
                    $objColor = $defaultColor

                    if (-not [string]::IsNullOrEmpty($objPid) -and -not [string]::IsNullOrEmpty($objPIndex) -and $palette.ContainsKey("$objPid`:$objPIndex")) {
                        $objColor = $palette["$objPid`:$objPIndex"]
                    }
                    elseif (-not [string]::IsNullOrEmpty($objPid) -and $palette.ContainsKey($objPid)) {
                        $objColor = $palette[$objPid]
                    }

                    $meshNode = $obj.SelectSingleNode("m:mesh", $nsmgr)
                    if ($null -eq $meshNode) { continue }

                    $verts = New-Object System.Collections.Generic.List[object]
                    foreach ($vNode in $meshNode.SelectNodes("m:vertices/m:vertex", $nsmgr)) {
                        $verts.Add(@(
                            [double]$vNode.GetAttribute("x"),
                            [double]$vNode.GetAttribute("y"),
                            [double]$vNode.GetAttribute("z")
                        ))
                    }

                    $triNodes = $meshNode.SelectNodes("m:triangles/m:triangle", $nsmgr)
                    if ($null -eq $triNodes -or $triNodes.Count -eq 0 -or $verts.Count -eq 0) { continue }

                    $step = [Math]::Max(1, [int][Math]::Floor($triNodes.Count / $MaxTriangles))
                    for ($tIdx = 0; $tIdx -lt $triNodes.Count; $tIdx += $step) {
                        $tNode = $triNodes.Item($tIdx)
                        $i1 = [int]$tNode.GetAttribute("v1")
                        $i2 = [int]$tNode.GetAttribute("v2")
                        $i3 = [int]$tNode.GetAttribute("v3")
                        if ($i1 -ge 0 -and $i1 -lt $verts.Count -and
                            $i2 -ge 0 -and $i2 -lt $verts.Count -and
                            $i3 -ge 0 -and $i3 -lt $verts.Count) {

                            $triColor = $objColor
                            $tPid = $tNode.GetAttribute("pid")
                            $tP1 = $tNode.GetAttribute("p1")
                            if (-not [string]::IsNullOrEmpty($tPid) -and -not [string]::IsNullOrEmpty($tP1) -and $palette.ContainsKey("$tPid`:$tP1")) {
                                $triColor = $palette["$tPid`:$tP1"]
                            }
                            elseif (-not [string]::IsNullOrEmpty($tPid) -and $palette.ContainsKey($tPid)) {
                                $triColor = $palette[$tPid]
                            }

                            $tris.Add([PSCustomObject]@{
                                Verts = @($verts[$i1], $verts[$i2], $verts[$i3])
                                Color = $triColor
                            })
                        }
                        if ($tris.Count -ge $MaxTriangles) { break }
                    }
                    if ($tris.Count -ge $MaxTriangles) { break }
                }
                if ($tris.Count -ge $MaxTriangles) { break }
            }
        }
        finally {
            if ($null -ne $zip) { $zip.Dispose() }
        }
        return $tris
    }

    if ($ext -eq ".stl") {
        $bytes = [System.IO.File]::ReadAllBytes($FilePath)
        if ($bytes.Length -ge 84) {
            $triCount = [System.BitConverter]::ToUInt32($bytes, 80)
            $expectedLen = 84 + ([long]$triCount * 50)
            if ($triCount -gt 0 -and $expectedLen -eq $bytes.Length) {
                $step = [Math]::Max(1, [int][Math]::Floor($triCount / $MaxTriangles))
                for ($i = 0; $i -lt $triCount; $i += $step) {
                    $offset = 84 + ($i * 50)
                    $v1 = @(
                        [System.BitConverter]::ToSingle($bytes, $offset + 12),
                        [System.BitConverter]::ToSingle($bytes, $offset + 16),
                        [System.BitConverter]::ToSingle($bytes, $offset + 20)
                    )
                    $v2 = @(
                        [System.BitConverter]::ToSingle($bytes, $offset + 24),
                        [System.BitConverter]::ToSingle($bytes, $offset + 28),
                        [System.BitConverter]::ToSingle($bytes, $offset + 32)
                    )
                    $v3 = @(
                        [System.BitConverter]::ToSingle($bytes, $offset + 36),
                        [System.BitConverter]::ToSingle($bytes, $offset + 40),
                        [System.BitConverter]::ToSingle($bytes, $offset + 44)
                    )
                    $tris.Add([PSCustomObject]@{
                        Verts = @($v1, $v2, $v3)
                        Color = $defaultColor
                    })
                }
                return $tris
            }
        }

        $currentVerts = New-Object System.Collections.Generic.List[object]
        foreach ($line in [System.IO.File]::ReadLines($FilePath)) {
            $trimmed = $line.Trim()
            if ($trimmed.StartsWith("vertex ", [System.StringComparison]::OrdinalIgnoreCase)) {
                $parts = $trimmed.Split(@(' ', "`t"), [System.StringSplitOptions]::RemoveEmptyEntries)
                if ($parts.Length -ge 4) {
                    $currentVerts.Add(@([double]$parts[1], [double]$parts[2], [double]$parts[3]))
                    if ($currentVerts.Count -eq 3) {
                        $tris.Add([PSCustomObject]@{
                            Verts = @($currentVerts[0], $currentVerts[1], $currentVerts[2])
                            Color = $defaultColor
                        })
                        $currentVerts.Clear()
                        if ($tris.Count -ge $MaxTriangles) { break }
                    }
                }
            }
        }
        return $tris
    }

    if ($ext -eq ".obj") {
        $verts = New-Object System.Collections.Generic.List[object]
        $rawFaces = New-Object System.Collections.Generic.List[object]

        foreach ($line in [System.IO.File]::ReadLines($FilePath)) {
            $trimmed = $line.Trim()
            if ($trimmed.StartsWith("v ", [System.StringComparison]::OrdinalIgnoreCase)) {
                $parts = $trimmed.Split(@(' ', "`t"), [System.StringSplitOptions]::RemoveEmptyEntries)
                if ($parts.Length -ge 4) {
                    $verts.Add(@([double]$parts[1], [double]$parts[2], [double]$parts[3]))
                }
            }
            elseif ($trimmed.StartsWith("f ", [System.StringComparison]::OrdinalIgnoreCase)) {
                $parts = $trimmed.Split(@(' ', "`t"), [System.StringSplitOptions]::RemoveEmptyEntries)
                if ($parts.Length -ge 4) {
                    $idxList = New-Object System.Collections.Generic.List[int]
                    for ($p = 1; $p -lt $parts.Length; $p++) {
                        $token = $parts[$p].Split('/')[0]
                        $vIdx = 0
                        if ([int]::TryParse($token, [ref]$vIdx)) {
                            if ($vIdx -lt 0) { $vIdx = $verts.Count + $vIdx } else { $vIdx = $vIdx - 1 }
                            if ($vIdx -ge 0 -and $vIdx -lt $verts.Count) {
                                $idxList.Add($vIdx)
                            }
                        }
                    }
                    if ($idxList.Count -ge 3) {
                        for ($k = 1; $k -lt ($idxList.Count - 1); $k++) {
                            $rawFaces.Add(@($idxList[0], $idxList[$k], $idxList[$k + 1]))
                        }
                    }
                }
            }
        }

        if ($rawFaces.Count -gt 0) {
            $step = [Math]::Max(1, [int][Math]::Floor($rawFaces.Count / $MaxTriangles))
            for ($f = 0; $f -lt $rawFaces.Count; $f += $step) {
                $face = $rawFaces[$f]
                $tris.Add([PSCustomObject]@{
                    Verts = @($verts[$face[0]], $verts[$face[1]], $verts[$face[2]])
                    Color = $defaultColor
                })
            }
        }
    }

    return $tris
}

function New-Model3DPreviewBitmap {
    param(
        [string]$FilePath,
        [int]$Width = 360,
        [int]$Height = 240
    )

    $ext = [System.IO.Path]::GetExtension($FilePath).ToLowerInvariant()
    $isStep = ($ext -eq ".step" -or $ext -eq ".stp")

    $tris = $null
    $segments = $null

    if ($isStep) {
        $segments = Read-StepWireframeSegments -FilePath $FilePath
        if ($null -eq $segments -or $segments.Count -eq 0) { return $null }
    }
    else {
        $tris = Read-MeshTriangles -FilePath $FilePath
        if ($null -eq $tris -or $tris.Count -eq 0) { return $null }
    }

    $minX = [double]::PositiveInfinity; $minY = [double]::PositiveInfinity; $minZ = [double]::PositiveInfinity
    $maxX = [double]::NegativeInfinity; $maxY = [double]::NegativeInfinity; $maxZ = [double]::NegativeInfinity

    if ($isStep) {
        foreach ($s in $segments) {
            foreach ($pt in @($s.Start, $s.End)) {
                if ($pt[0] -lt $minX) { $minX = $pt[0] }
                if ($pt[1] -lt $minY) { $minY = $pt[1] }
                if ($pt[2] -lt $minZ) { $minZ = $pt[2] }
                if ($pt[0] -gt $maxX) { $maxX = $pt[0] }
                if ($pt[1] -gt $maxY) { $maxY = $pt[1] }
                if ($pt[2] -gt $maxZ) { $maxZ = $pt[2] }
            }
        }
    }
    else {
        foreach ($t in $tris) {
            foreach ($v in $t.Verts) {
                if ($v[0] -lt $minX) { $minX = $v[0] }
                if ($v[1] -lt $minY) { $minY = $v[1] }
                if ($v[2] -lt $minZ) { $minZ = $v[2] }
                if ($v[0] -gt $maxX) { $maxX = $v[0] }
                if ($v[1] -gt $maxY) { $maxY = $v[1] }
                if ($v[2] -gt $maxZ) { $maxZ = $v[2] }
            }
        }
    }

    $cx = ($minX + $maxX) / 2.0
    $cy = ($minY + $maxY) / 2.0
    $cz = ($minZ + $maxZ) / 2.0
    $span = [Math]::Max(1e-6, [Math]::Max(($maxX - $minX), [Math]::Max(($maxY - $minY), ($maxZ - $minZ))))

    $yaw = 0.65
    $pitch = -0.52
    $cosY = [Math]::Cos($yaw); $sinY = [Math]::Sin($yaw)
    $cosP = [Math]::Cos($pitch); $sinP = [Math]::Sin($pitch)

    $scale = ([Math]::Min($Width, $Height) * 0.62) / $span
    $halfW = $Width / 2.0
    $halfH = $Height / 2.0

    $bmp = New-Object System.Drawing.Bitmap($Width, $Height)
    $gfx = [System.Drawing.Graphics]::FromImage($bmp)
    $brushes = @{}
    $pens = @{}

    try {
        $gfx.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
        $gfx.Clear($BgDark)

        $labelBrush = New-Object System.Drawing.SolidBrush($FgMuted)
        $labelFont = New-Object System.Drawing.Font("Segoe UI", 8)

        try {
            $extUpper = $ext.TrimStart('.').ToUpperInvariant()

            if ($isStep) {
                $stepPen = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(220, 159, 103, 255), 1.1)
                try {
                    foreach ($s in $segments) {
                        $sx = $s.Start[0] - $cx; $sy = $s.Start[1] - $cy; $sz = $s.Start[2] - $cz
                        $sx1 = ($sx * $cosY) + ($sz * $sinY)
                        $sz1 = (-$sx * $sinY) + ($sz * $cosY)
                        $sy2 = ($sy * $cosP) - ($sz1 * $sinP)

                        $ex = $s.End[0] - $cx; $ey = $s.End[1] - $cy; $ez = $s.End[2] - $cz
                        $ex1 = ($ex * $cosY) + ($ez * $sinY)
                        $ez1 = (-$ex * $sinY) + ($ez * $cosY)
                        $ey2 = ($ey * $cosP) - ($ez1 * $sinP)

                        $p1 = New-Object System.Drawing.PointF([float]($halfW + ($sx1 * $scale)), [float]($halfH - ($sy2 * $scale)))
                        $p2 = New-Object System.Drawing.PointF([float]($halfW + ($ex1 * $scale)), [float]($halfH - ($ey2 * $scale)))
                        $gfx.DrawLine($stepPen, $p1, $p2)
                    }
                }
                finally {
                    $stepPen.Dispose()
                }
                $gfx.DrawString("$extUpper Preview ($($segments.Count) segs)", $labelFont, $labelBrush, 8, 6)
            }
            else {
                foreach ($t in $tris) {
                    $argb = $t.Color.ToArgb()
                    if (-not $brushes.ContainsKey($argb)) {
                        $brushes[$argb] = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(75, $t.Color.R, $t.Color.G, $t.Color.B))
                        $pens[$argb] = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(215, $t.Color.R, $t.Color.G, $t.Color.B), 1.0)
                    }

                    $pts = New-Object System.Drawing.PointF[] 3
                    for ($i = 0; $i -lt 3; $i++) {
                        $x = $t.Verts[$i][0] - $cx
                        $y = $t.Verts[$i][1] - $cy
                        $z = $t.Verts[$i][2] - $cz

                        $x1 = ($x * $cosY) + ($z * $sinY)
                        $z1 = (-$x * $sinY) + ($z * $cosY)
                        $y2 = ($y * $cosP) - ($z1 * $sinP)

                        $px = $halfW + ($x1 * $scale)
                        $py = $halfH - ($y2 * $scale)
                        $pts[$i] = New-Object System.Drawing.PointF([float]$px, [float]$py)
                    }
                    $gfx.FillPolygon($brushes[$argb], $pts)
                    $gfx.DrawPolygon($pens[$argb], $pts)
                }
                $gfx.DrawString("$extUpper Preview ($($tris.Count) tris)", $labelFont, $labelBrush, 8, 6)
            }
        }
        finally {
            foreach ($b in $brushes.Values) { $b.Dispose() }
            foreach ($p in $pens.Values) { $p.Dispose() }
            $labelBrush.Dispose()
            $labelFont.Dispose()
        }
    }
    finally {
        $gfx.Dispose()
    }

    return $bmp
}

function Format-FileSize {
    param([long]$Bytes)
    $units = @("B", "KB", "MB", "GB", "TB")
    [double]$val = $Bytes
    $idx = 0
    while ($val -ge 1024 -and $idx -lt ($units.Count - 1)) {
        $val /= 1024
        $idx++
    }
    if ($idx -eq 0) { return "$([long]$val) $($units[$idx])" }
    return ("{0:N1} {1}" -f $val, $units[$idx])
}

function Open-FileExternally {
    param([string]$FilePath)
    if ([string]::IsNullOrWhiteSpace($FilePath)) { return }
    try {
        Start-Process -FilePath $FilePath
    }
    catch {
        [System.Windows.Forms.MessageBox]::Show(
            "Could not open file:`n$($_.Exception.Message)",
            "Error",
            [System.Windows.Forms.MessageBoxButtons]::OK,
            [System.Windows.Forms.MessageBoxIcon]::Error
        ) | Out-Null
    }
}

function Show-DuplicateReviewer {
    param(
        [System.Collections.Generic.List[object]]$Pairs,
        $ReviewStore,
        $CheckedStore
    )

    $safeInvoke = {
        param([scriptblock]$Action)
        try {
            & $Action
        }
        catch {
            $detail = "$($_.Exception.Message)`n`n$($_.ScriptStackTrace)"
            [System.Windows.Forms.MessageBox]::Show(
                "Action failed:`n$detail",
                "Error",
                [System.Windows.Forms.MessageBoxButtons]::OK,
                [System.Windows.Forms.MessageBoxIcon]::Error
            ) | Out-Null
        }
    }

    $form = New-Object System.Windows.Forms.Form
    $form.Text = "Duplicate File Reviewer"
    $form.Size = New-Object System.Drawing.Size(980, 650)
    $form.MinimumSize = New-Object System.Drawing.Size(820, 550)
    $form.BackColor = $BgDark
    $form.ForeColor = $FgText
    $form.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterScreen

    $headerLabel = New-Object System.Windows.Forms.Label
    $headerLabel.Dock = [System.Windows.Forms.DockStyle]::Top
    $headerLabel.Height = 34
    $headerLabel.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
    $headerLabel.Font = New-Object System.Drawing.Font("Segoe UI", 13, [System.Drawing.FontStyle]::Bold)
    $headerLabel.ForeColor = $FgText
    $headerLabel.BackColor = $BgDark
    $headerLabel.Padding = New-Object System.Windows.Forms.Padding(0, 8, 0, 0)

    $depthLabel = New-Object System.Windows.Forms.Label
    $depthLabel.Dock = [System.Windows.Forms.DockStyle]::Top
    $depthLabel.Height = 24
    $depthLabel.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
    $depthLabel.Font = New-Object System.Drawing.Font("Segoe UI", 10, [System.Drawing.FontStyle]::Bold)
    $depthLabel.ForeColor = $FgMuted
    $depthLabel.BackColor = $BgDark

    $actionsPanel = New-Object System.Windows.Forms.Panel
    $actionsPanel.Dock = [System.Windows.Forms.DockStyle]::Bottom
    $actionsPanel.Height = 62
    $actionsPanel.BackColor = $BgDark
    $actionsPanel.Padding = New-Object System.Windows.Forms.Padding(12, 12, 12, 12)

    $btnKeepLeft = New-Object System.Windows.Forms.Button
    $btnKeepLeft.Text = "Keep Left"
    $btnKeepLeft.Size = New-Object System.Drawing.Size(130, 36)
    $btnKeepLeft.Location = New-Object System.Drawing.Point(12, 12)
    $btnKeepLeft.BackColor = $PurpleAccent
    $btnKeepLeft.ForeColor = $FgText
    $btnKeepLeft.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnKeepLeft.FlatAppearance.BorderColor = $PurpleBright

    $btnKeepRight = New-Object System.Windows.Forms.Button
    $btnKeepRight.Text = "Keep Right"
    $btnKeepRight.Size = New-Object System.Drawing.Size(130, 36)
    $btnKeepRight.BackColor = $PurpleAccent
    $btnKeepRight.ForeColor = $FgText
    $btnKeepRight.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnKeepRight.FlatAppearance.BorderColor = $PurpleBright

    $btnKeepBoth = New-Object System.Windows.Forms.Button
    $btnKeepBoth.Text = "Keep Both"
    $btnKeepBoth.Size = New-Object System.Drawing.Size(125, 36)
    $btnKeepBoth.BackColor = $BgElevated
    $btnKeepBoth.ForeColor = $FgText
    $btnKeepBoth.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnKeepBoth.FlatAppearance.BorderColor = $PurpleDark

    $btnBinBoth = New-Object System.Windows.Forms.Button
    $btnBinBoth.Text = "Bin Both"
    $btnBinBoth.Size = New-Object System.Drawing.Size(125, 36)
    $btnBinBoth.BackColor = $PurpleDark
    $btnBinBoth.ForeColor = $FgText
    $btnBinBoth.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnBinBoth.FlatAppearance.BorderColor = $PurpleBright

    $actionsPanel.Controls.AddRange(@($btnKeepLeft, $btnKeepBoth, $btnBinBoth, $btnKeepRight))

    $centerLayout = New-Object System.Windows.Forms.TableLayoutPanel
    $centerLayout.Dock = [System.Windows.Forms.DockStyle]::Fill
    $centerLayout.ColumnCount = 2
    $centerLayout.RowCount = 1
    $centerLayout.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Percent, 50))) | Out-Null
    $centerLayout.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Percent, 50))) | Out-Null
    $centerLayout.BackColor = $BgDark
    $centerLayout.Padding = New-Object System.Windows.Forms.Padding(10)

    function New-SidePanel {
        param([string]$Title)

        $group = New-Object System.Windows.Forms.GroupBox
        $group.Text = $Title
        $group.Dock = [System.Windows.Forms.DockStyle]::Fill
        $group.BackColor = $BgPanel
        $group.ForeColor = $PurpleBright
        $group.Font = New-Object System.Drawing.Font("Segoe UI", 10, [System.Drawing.FontStyle]::Bold)
        $group.Padding = New-Object System.Windows.Forms.Padding(10)

        $info = New-Object System.Windows.Forms.Label
        $info.Dock = [System.Windows.Forms.DockStyle]::Top
        $info.Height = 86
        $info.BackColor = $BgPanel
        $info.ForeColor = $FgText
        $info.Font = New-Object System.Drawing.Font("Segoe UI", 9)

        $openBtn = New-Object System.Windows.Forms.Button
        $openBtn.Text = "Open File"
        $openBtn.Dock = [System.Windows.Forms.DockStyle]::Bottom
        $openBtn.Height = 34
        $openBtn.BackColor = $BgElevated
        $openBtn.ForeColor = $FgText
        $openBtn.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
        $openBtn.FlatAppearance.BorderColor = $PurpleAccent
        $openBtn.Add_Click({
            $targetPath = [string]$this.Tag
            if (-not [string]::IsNullOrWhiteSpace($targetPath)) {
                Open-FileExternally -FilePath $targetPath
            }
        })

        $previewPanel = New-Object System.Windows.Forms.Panel
        $previewPanel.Dock = [System.Windows.Forms.DockStyle]::Fill
        $previewPanel.BackColor = $BgDark
        $previewPanel.Margin = New-Object System.Windows.Forms.Padding(0, 6, 0, 8)

        $picBox = New-Object System.Windows.Forms.PictureBox
        $picBox.Dock = [System.Windows.Forms.DockStyle]::Fill
        $picBox.SizeMode = [System.Windows.Forms.PictureBoxSizeMode]::Zoom
        $picBox.BackColor = $BgDark
        $picBox.Visible = $false

        $textPreview = New-Object System.Windows.Forms.Label
        $textPreview.Dock = [System.Windows.Forms.DockStyle]::Fill
        $textPreview.BackColor = $BgDark
        $textPreview.ForeColor = $FgMuted
        $textPreview.Font = New-Object System.Drawing.Font("Consolas", 9)
        $textPreview.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter

        $previewPanel.Controls.Add($picBox)
        $previewPanel.Controls.Add($textPreview)

        $group.Controls.Add($previewPanel)
        $group.Controls.Add($openBtn)
        $group.Controls.Add($info)

        return @{
            Group       = $group
            Info        = $info
            PicBox      = $picBox
            TextPreview = $textPreview
            OpenBtn     = $openBtn
        }
    }

    $leftSide = New-SidePanel -Title "Left File"
    $rightSide = New-SidePanel -Title "Right File"
    $centerLayout.Controls.Add($leftSide.Group, 0, 0)
    $centerLayout.Controls.Add($rightSide.Group, 1, 0)

    $form.Controls.Add($centerLayout)
    $form.Controls.Add($depthLabel)
    $form.Controls.Add($headerLabel)
    $form.Controls.Add($actionsPanel)

    $layoutActionButtons = {
        $margin = 12
        $gap = 12
        $y = 12
        $btnKeepLeft.Location = New-Object System.Drawing.Point($margin, $y)
        $btnKeepRight.Location = New-Object System.Drawing.Point([Math]::Max($margin, ($actionsPanel.Width - $btnKeepRight.Width - $margin)), $y)

        $centerGroupWidth = $btnKeepBoth.Width + $btnBinBoth.Width + $gap
        $minCenterX = $btnKeepLeft.Right + $gap
        $maxCenterX = $btnKeepRight.Left - $gap - $centerGroupWidth
        $idealCenterX = [int](($actionsPanel.Width - $centerGroupWidth) / 2)
        $centerX = [Math]::Max($minCenterX, [Math]::Min($maxCenterX, $idealCenterX))

        $btnKeepBoth.Location = New-Object System.Drawing.Point($centerX, $y)
        $btnBinBoth.Location  = New-Object System.Drawing.Point(($centerX + $btnKeepBoth.Width + $gap), $y)
    }
    $actionsPanel.Add_Resize($layoutActionButtons)
    & $layoutActionButtons

    $state = @{
        Index = 0
    }

    $populateSide = {
        param($Side, [string]$FilePath, [int]$Depth)

        if ($null -ne $Side.PicBox.Image) {
            $oldImg = $Side.PicBox.Image
            $Side.PicBox.Image = $null
            $oldImg.Dispose()
        }

        $infoObj = New-Object System.IO.FileInfo($FilePath)
        $mtimeStr = $infoObj.LastWriteTime.ToString("yyyy-MM-dd HH:mm:ss")
        $sizeStr = Format-FileSize -Bytes $infoObj.Length

        $Side.Info.Text = "File: $($infoObj.Name)`nPath: $FilePath`nDepth: $Depth levels | Size: $sizeStr`nModified: $mtimeStr"
        $Side.OpenBtn.Tag = $FilePath

        $ext = $infoObj.Extension.ToLowerInvariant()
        if ($ImageExts -contains $ext) {
            try {
                $bytes = [System.IO.File]::ReadAllBytes($FilePath)
                $ms = [System.IO.MemoryStream]::new($bytes)
                $img = [System.Drawing.Image]::FromStream($ms)
                $Side.PicBox.Image = $img
                $Side.PicBox.Visible = $true
                $Side.TextPreview.Visible = $false
                return
            }
            catch {
                if ($ext -eq ".webp") {
                    try {
                        $webpBmp = New-WebpPreviewBitmap -FilePath $FilePath
                        if ($null -ne $webpBmp) {
                            $Side.PicBox.Image = $webpBmp
                            $Side.PicBox.Visible = $true
                            $Side.TextPreview.Visible = $false
                            return
                        }
                    }
                    catch { }
                }
            }
        }
        elseif ($VideoExts -contains $ext) {
            try {
                $w = [Math]::Max(320, [int]$Side.PicBox.Width)
                $h = [Math]::Max(200, [int]$Side.PicBox.Height)
                $vidBmp = New-VideoPreviewBitmap -FilePath $FilePath -MaxWidth $w -MaxHeight $h
                if ($null -ne $vidBmp) {
                    $Side.PicBox.Image = $vidBmp
                    $Side.PicBox.Visible = $true
                    $Side.TextPreview.Visible = $false
                    return
                }
            }
            catch { }
        }
        elseif ($Model3DExts -contains $ext) {
            try {
                $w = [Math]::Max(240, [int]$Side.PicBox.Width)
                $h = [Math]::Max(160, [int]$Side.PicBox.Height)
                $meshBmp = New-Model3DPreviewBitmap -FilePath $FilePath -Width $w -Height $h
                if ($null -ne $meshBmp) {
                    $Side.PicBox.Image = $meshBmp
                    $Side.PicBox.Visible = $true
                    $Side.TextPreview.Visible = $false
                    return
                }
            }
            catch { }
        }
        elseif ($TextExts -contains $ext) {
            try {
                $reader = New-Object System.IO.StreamReader($FilePath)
                $buffer = New-Object char[] 500
                $readCount = $reader.Read($buffer, 0, 500)
                $reader.Close()
                $snippet = if ($readCount -gt 0) { -join $buffer[0..($readCount - 1)] } else { "(empty file)" }

                $Side.PicBox.Visible = $false
                $Side.TextPreview.TextAlign = [System.Drawing.ContentAlignment]::TopLeft
                $Side.TextPreview.Text = $snippet
                $Side.TextPreview.Visible = $true
                return
            }
            catch { }
        }

        $Side.PicBox.Visible = $false
        $Side.TextPreview.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
        $Side.TextPreview.ForeColor = $FgMuted
        $extLabel = if ([string]::IsNullOrEmpty($ext)) { "file" } else { $ext }
        $Side.TextPreview.Text = "No inline preview for $extLabel`nClick 'Open File' to view."
        $Side.TextPreview.Visible = $true
    }

    $loadPair = {
        while ($state.Index -lt $Pairs.Count) {
            $p = $Pairs[$state.Index]
            $lPath = [string]$p.Left
            $rPath = [string]$p.Right
            $pKey = Get-PairKey -LeftPath $lPath -RightPath $rPath
            $alreadyChecked = Test-PairAlreadyChecked -CheckedStore $CheckedStore -LeftPath $lPath -RightPath $rPath
            if (-not $ReviewStore.SeenKeys.ContainsKey($pKey) -and -not $alreadyChecked -and (Test-Path -LiteralPath $lPath) -and (Test-Path -LiteralPath $rPath)) {
                break
            }
            $state.Index++
        }

        if ($state.Index -ge $Pairs.Count) {
            [System.Windows.Forms.MessageBox]::Show(
                "All remaining duplicate pairs have been reviewed!",
                "Done",
                [System.Windows.Forms.MessageBoxButtons]::OK,
                [System.Windows.Forms.MessageBoxIcon]::Information
            ) | Out-Null
            $form.Close()
            return
        }

        $current = $Pairs[$state.Index]
        $leftPath = [string]$current.Left
        $rightPath = [string]$current.Right
        $leftDepth = Get-PathDepth -FullPath $leftPath
        $rightDepth = Get-PathDepth -FullPath $rightPath

        $headerLabel.Text = "Duplicate $($state.Index + 1) of $($Pairs.Count)"
        $depthLabel.Text = "Depths: Left $leftDepth vs Right $rightDepth - choose which to keep"

        & $populateSide $leftSide $leftPath $leftDepth
        & $populateSide $rightSide $rightPath $rightDepth
    }

    $deleteSide = {
        param([int]$SideIdx)
        if ($state.Index -ge $Pairs.Count) { return }
        $current = $Pairs[$state.Index]
        $target = if ($SideIdx -eq 0) { [string]$current.Left } else { [string]$current.Right }

        try {
            Move-ToBin -FullPath $target
        }
        catch {
            [System.Windows.Forms.MessageBox]::Show(
                "Could not send file to bin:`n$($_.Exception.Message)",
                "Error",
                [System.Windows.Forms.MessageBoxButtons]::OK,
                [System.Windows.Forms.MessageBoxIcon]::Error
            ) | Out-Null
            return
        }

        $state.Index++
        & $loadPair
    }

    $deleteBoth = {
        if ($state.Index -ge $Pairs.Count) { return }
        $current = $Pairs[$state.Index]
        $errors = New-Object System.Collections.Generic.List[string]
        $targets = New-Object System.Collections.Generic.List[string]
        [void]$targets.Add([string]$current.Left)
        [void]$targets.Add([string]$current.Right)

        foreach ($target in $targets) {
            if (Test-Path -LiteralPath $target) {
                try {
                    Move-ToBin -FullPath $target
                }
                catch {
                    $errors.Add("${target}: $($_.Exception.Message)")
                }
            }
        }

        if ($errors.Count -gt 0) {
            [System.Windows.Forms.MessageBox]::Show(
                "Could not send one or both files to bin:`n$($errors -join "`n")",
                "Error",
                [System.Windows.Forms.MessageBoxButtons]::OK,
                [System.Windows.Forms.MessageBoxIcon]::Error
            ) | Out-Null
            return
        }

        $state.Index++
        & $loadPair
    }

    # Keep Left bins Right (index 1); Keep Right bins Left (index 0)
    $btnKeepLeft.Add_Click({ & $safeInvoke { & $deleteSide 1 } })
    $btnKeepRight.Add_Click({ & $safeInvoke { & $deleteSide 0 } })
    $btnBinBoth.Add_Click({ & $safeInvoke { & $deleteBoth } })
    $btnKeepBoth.Add_Click({
        & $safeInvoke {
            if ($state.Index -lt $Pairs.Count) {
                $current = $Pairs[$state.Index]
                $added = Add-CheckedPairToStore -Store $CheckedStore -LeftPath ([string]$current.Left) -RightPath ([string]$current.Right) -Reason "ui_keep_both"
                if ($added) {
                    Write-Host "[CHECKED KEEP BOTH - SAVED TO checked.json] $([string]$current.Left) | $([string]$current.Right)"
                }
            }
            $state.Index++
            & $loadPair
        }
    })

    $form.Add_Shown({ & $safeInvoke $loadPair })
    $form.Add_FormClosing({
        try {
            Save-ReviewStore -Store $ReviewStore
            Save-ReviewStore -Store $CheckedStore
            if ($null -ne $leftSide.PicBox.Image) {
                $imgL = $leftSide.PicBox.Image
                $leftSide.PicBox.Image = $null
                $imgL.Dispose()
            }
            if ($null -ne $rightSide.PicBox.Image) {
                $imgR = $rightSide.PicBox.Image
                $rightSide.PicBox.Image = $null
                $imgR.Dispose()
            }
        }
        catch {
            # Ignore pipeline teardown exceptions when closing the window
        }
    })

    [void]$form.ShowDialog()
}

function Main {
    $mutexCreated = $false
    $mutex = New-Object System.Threading.Mutex($true, "Global\FileCleanerDuplicateReviewerMutex", [ref]$mutexCreated)
    if (-not $mutexCreated) {
        Write-Host "Another instance of File cleaner is already running. Exiting duplicate run."
        $mutex.Dispose()
        return
    }

    try {
        $reviewStore = Import-ReviewStore -JsonPath $ReviewJsonPath
        $checkedStore = Import-CheckedStore -JsonPath $CheckedJsonPath
        Write-Host "Review store: $($reviewStore.Path) | Loaded pairs: $($reviewStore.SeenKeys.Count)"
        Write-Host "Checked store: $($checkedStore.Path) | Loaded pairs: $($checkedStore.SeenKeys.Count)"
        $scanCache = Import-ScanCache -CachePath $ScanCacheJsonPath

        $exeTrashed = Invoke-AutoBinOldDownloadsExe -DownloadsDir $DownloadsFolder
        if ($exeTrashed -gt 0) {
            Write-Host "Sent $exeTrashed old .exe file(s) in Downloads to the bin."
        }

        $pairs = Get-DuplicatePairs -TargetFolders $Folders -ReviewStore $reviewStore -CheckedStore $checkedStore -ScanCache $scanCache
        if ($null -eq $pairs -or $pairs.Count -eq 0) {
            Write-Host "No duplicate files found."
            return
        }

        $pruneResult = Invoke-AutoPrunePairs -Pairs $pairs -ReviewStore $reviewStore
        Write-Host "Sent $($pruneResult.TrashedCount) duplicate file(s) to the Recycle Bin/Trash."

        if ($pruneResult.RemainingForUi.Count -eq 0) {
            Write-Host "No remaining duplicate pairs left for UI review."
            return
        }

        Show-DuplicateReviewer -Pairs $pruneResult.RemainingForUi -ReviewStore $reviewStore -CheckedStore $checkedStore
    }
    finally {
        Save-ReviewStore -Store $ReviewStore
        Save-ReviewStore -Store $CheckedStore
        if ($mutexCreated) {
            try { $mutex.ReleaseMutex() } catch { }
        }
        $mutex.Dispose()
    }
}

Main

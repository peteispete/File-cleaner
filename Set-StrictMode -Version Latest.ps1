Set-StrictMode -Version Latest
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName Microsoft.VisualBasic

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
    "3mf",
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

$ImageExts = @(".jpg", ".jpeg", ".png", ".gif", ".bmp", ".webp")
$TextExts  = @(".txt", ".md", ".csv", ".py", ".json", ".log")

$CopySuffixRegex      = [regex]::new("(?:\s*\([^()]+\))+$")
$SingleParenRegex     = [regex]::new("\s*\([^()]+\)")
$BasketballVRegex     = [regex]::new("\bbasketball\s*v\b", [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
$TorWordRegex         = [regex]::new("\btor\b", [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)

# Black & purple palette
$BgDark       = [System.Drawing.ColorTranslator]::FromHtml("#0c0914")
$BgPanel      = [System.Drawing.ColorTranslator]::FromHtml("#161024")
$BgElevated   = [System.Drawing.ColorTranslator]::FromHtml("#221738")
$PurpleAccent = [System.Drawing.ColorTranslator]::FromHtml("#7c3aed")
$PurpleBright = [System.Drawing.ColorTranslator]::FromHtml("#9f67ff")
$PurpleDark   = [System.Drawing.ColorTranslator]::FromHtml("#4c1d95")
$FgText       = [System.Drawing.ColorTranslator]::FromHtml("#f3e8ff")
$FgMuted      = [System.Drawing.ColorTranslator]::FromHtml("#b794f4")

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

function Get-CopySuffixCount {
    param([string]$FullPath)
    $stem = [System.IO.Path]::GetFileNameWithoutExtension($FullPath)
    return $SingleParenRegex.Matches($stem).Count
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
    param([string[]]$TargetFolders)
    $grouped = @{}
    $skippedBlacklisted = 0
    $scannedFiles = 0

    foreach ($folder in $TargetFolders) {
        if (-not (Test-Path -LiteralPath $folder)) { continue }

        $stack = New-Object System.Collections.Stack
        $stack.Push($folder)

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
                    $scannedFiles++
                    if ($scannedFiles % 1000 -eq 0) {
                        Write-Host "Scanned $scannedFiles files..."
                    }

                    if (Test-Blacklisted -FullPath $file) {
                        $skippedBlacklisted++
                        continue
                    }

                    $stem = [System.IO.Path]::GetFileNameWithoutExtension($file)
                    $ext = [System.IO.Path]::GetExtension($file).ToLowerInvariant()
                    $normStem = Get-NormalizedStem -Stem $stem
                    $key = "$normStem|$ext"

                    if (-not $grouped.ContainsKey($key)) {
                        $grouped[$key] = New-Object System.Collections.Generic.List[string]
                    }
                    $grouped[$key].Add($file)
                }
            }
            catch {
                Write-Warning "[ERROR] Scanning ${currentDir}: $($_.Exception.Message)"
            }
        }
    }

    Write-Host "Finished scanning $scannedFiles files."
    if ($skippedBlacklisted -gt 0) {
        Write-Host "Skipped $skippedBlacklisted blacklisted/excluded file(s)."
    }

    $pairs = New-Object System.Collections.Generic.List[object]
    foreach ($matches in $grouped.Values) {
        if ($matches.Count -lt 2) { continue }

        $sorted = $matches | Sort-Object -Property {
            try { (Get-Item -LiteralPath $_ -ErrorAction Stop).LastWriteTime }
            catch { [datetime]::MinValue }
        } -Descending

        $base = $sorted[0]
        for ($i = 1; $i -lt $sorted.Count; $i++) {
            $pairs.Add([PSCustomObject]@{
                Left  = $base
                Right = $sorted[$i]
            })
        }
    }

    return $pairs
}

function Invoke-AutoPrunePairs {
    param([System.Collections.Generic.List[object]]$Pairs)

    $remainingForUi = New-Object System.Collections.Generic.List[object]
    $trashedCount = 0
    $keptBothDocs = 0

    foreach ($pair in $Pairs) {
        $left = $pair.Left
        $right = $pair.Right

        if (-not ((Test-Path -LiteralPath $left) -and (Test-Path -LiteralPath $right))) {
            continue
        }

        if ((Test-AutoKeepDoc -FullPath $left) -or (Test-AutoKeepDoc -FullPath $right)) {
            $keptBothDocs++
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
        Write-Host "Auto-kept both files for $keptBothDocs README/license/author pair(s)."
    }

    return [PSCustomObject]@{
        RemainingForUi = $remainingForUi
        TrashedCount   = $trashedCount
    }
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
    param([System.Collections.Generic.List[object]]$Pairs)

    $form = New-Object System.Windows.Forms.Form
    $form.Text = "Duplicate File Reviewer"
    $form.Size = New-Object System.Drawing.Size(900, 620)
    $form.MinimumSize = New-Object System.Drawing.Size(760, 520)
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

    $btnBinLeft = New-Object System.Windows.Forms.Button
    $btnBinLeft.Text = "Bin Left (Keep Right)"
    $btnBinLeft.Size = New-Object System.Drawing.Size(165, 36)
    $btnBinLeft.BackColor = $PurpleAccent
    $btnBinLeft.ForeColor = $FgText
    $btnBinLeft.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnBinLeft.FlatAppearance.BorderColor = $PurpleBright

    $btnSkip = New-Object System.Windows.Forms.Button
    $btnSkip.Text = "Keep Both / Skip"
    $btnSkip.Size = New-Object System.Drawing.Size(150, 36)
    $btnSkip.BackColor = $BgElevated
    $btnSkip.ForeColor = $FgText
    $btnSkip.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnSkip.FlatAppearance.BorderColor = $PurpleAccent

    $btnBinRight = New-Object System.Windows.Forms.Button
    $btnBinRight.Text = "Bin Right (Keep Left)"
    $btnBinRight.Size = New-Object System.Drawing.Size(165, 36)
    $btnBinRight.BackColor = $PurpleAccent
    $btnBinRight.ForeColor = $FgText
    $btnBinRight.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnBinRight.FlatAppearance.BorderColor = $PurpleBright

    $actionsPanel.Controls.AddRange(@($btnBinLeft, $btnSkip, $btnBinRight))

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
        $group.Font = New-Object System.Drawing.Font("Segoe UI", 10, [System.Windows.Forms.FontStyle]::Bold)
        $group.Padding = New-Object System.Windows.Forms.Padding(10)

        $info = New-Object System.Windows.Forms.Label
        $info.Dock = [System.Windows.Forms.DockStyle]::Top
        $info.Height = 86
        $info.BackColor = $BgPanel
        $info.ForeColor = $FgText
        $info.Font = New-Object System.Drawing.Font("Segoe UI", 9)

        $openBtn = New-Object System.Windows.Forms.Button
        $openBtn.Text = "Open Externally"
        $openBtn.Dock = [System.Windows.Forms.DockStyle]::Bottom
        $openBtn.Height = 32
        $openBtn.BackColor = $BgElevated
        $openBtn.ForeColor = $FgText
        $openBtn.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
        $openBtn.FlatAppearance.BorderColor = $PurpleAccent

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

    $centerButtons = {
        $totalWidth = $btnBinLeft.Width + $btnSkip.Width + $btnBinRight.Width + 24
        $startX = [Math]::Max(10, [int](($actionsPanel.Width - $totalWidth) / 2))
        $y = 12
        $btnBinLeft.Location = New-Object System.Drawing.Point($startX, $y)
        $btnSkip.Location = New-Object System.Drawing.Point(($startX + $btnBinLeft.Width + 12), $y)
        $btnBinRight.Location = New-Object System.Drawing.Point(($startX + $btnBinLeft.Width + $btnSkip.Width + 24), $y)
    }
    $actionsPanel.Add_Resize($centerButtons)
    & $centerButtons

    $state = @{
        Index = 0
    }

    $populateSide = {
        param($Side, [string]$FilePath, [int]$Depth)

        if ($Side.PicBox.Image -ne $null) {
            $oldImg = $Side.PicBox.Image
            $Side.PicBox.Image = $null
            $oldImg.Dispose()
        }

        $infoObj = New-Object System.IO.FileInfo($FilePath)
        $mtimeStr = $infoObj.LastWriteTime.ToString("yyyy-MM-dd HH:mm:ss")
        $sizeStr = Format-FileSize -Bytes $infoObj.Length

        $Side.Info.Text = "File: $($infoObj.Name)`nPath: $FilePath`nDepth: $Depth levels | Size: $sizeStr`nModified: $mtimeStr"

        $Side.OpenBtn.Tag = $FilePath
        $Side.OpenBtn.Remove_Click
        $Side.OpenBtn.Add_Click({
            Open-FileExternally -FilePath $this.Tag
        })

        $ext = $infoObj.Extension.ToLowerInvariant()
        if ($ImageExts -contains $ext) {
            try {
                $bytes = [System.IO.File]::ReadAllBytes($FilePath)
                $ms = New-Object System.IO.MemoryStream(, $bytes)
                $img = [System.Drawing.Image]::FromStream($ms)
                $Side.PicBox.Image = $img
                $Side.PicBox.Visible = $true
                $Side.TextPreview.Visible = $false
                return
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
        $Side.TextPreview.Text = "No inline preview for $extLabel`nClick 'Open Externally' to view."
        $Side.TextPreview.Visible = $true
    }

    $loadPair = {
        while ($state.Index -lt $Pairs.Count) {
            $p = $Pairs[$state.Index]
            if ((Test-Path -LiteralPath $p.Left) -and (Test-Path -LiteralPath $p.Right)) {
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
        $leftDepth = Get-PathDepth -FullPath $current.Left
        $rightDepth = Get-PathDepth -FullPath $current.Right

        $headerLabel.Text = "Duplicate $($state.Index + 1) of $($Pairs.Count)"
        $depthLabel.Text = "Depths: Left $leftDepth vs Right $rightDepth — choose which to keep"

        & $populateSide $leftSide $current.Left $leftDepth
        & $populateSide $rightSide $current.Right $rightDepth
    }

    $deleteSide = {
        param([int]$SideIdx)
        if ($state.Index -ge $Pairs.Count) { return }
        $current = $Pairs[$state.Index]
        $target = if ($SideIdx -eq 0) { $current.Left } else { $current.Right }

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

    $btnBinLeft.Add_Click({ & $deleteSide 0 })
    $btnBinRight.Add_Click({ & $deleteSide 1 })
    $btnSkip.Add_Click({
        $state.Index++
        & $loadPair
    })

    $form.Add_Shown($loadPair)
    $form.Add_FormClosing({
        if ($leftSide.PicBox.Image -ne $null) { $leftSide.PicBox.Image.Dispose() }
        if ($rightSide.PicBox.Image -ne $null) { $rightSide.PicBox.Image.Dispose() }
    })

    [void]$form.ShowDialog()
}

function Main {
    $exeTrashed = Invoke-AutoBinOldDownloadsExe -DownloadsDir $DownloadsFolder
    if ($exeTrashed -gt 0) {
        Write-Host "Sent $exeTrashed old .exe file(s) in Downloads to the bin."
    }

    $pairs = Get-DuplicatePairs -TargetFolders $Folders
    if ($pairs.Count -eq 0) {
        Write-Host "No duplicate files found."
        return
    }

    $pruneResult = Invoke-AutoPrunePairs -Pairs $pairs
    Write-Host "Sent $($pruneResult.TrashedCount) duplicate file(s) to the Recycle Bin/Trash."

    if ($pruneResult.RemainingForUi.Count -eq 0) {
        Write-Host "No remaining duplicate pairs left for UI review."
        return
    }

    Show-DuplicateReviewer -Pairs $pruneResult.RemainingForUi
}

Main
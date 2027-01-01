Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$ProjectRoot = Split-Path -Parent $PSScriptRoot
$RepoName = "ClashVNinja-iOS"

function Detect-LocalProxy {
    foreach ($port in @(6789, 7890, 7897, 10808)) {
        try {
            $tcp = New-Object System.Net.Sockets.TcpClient
            $iar = $tcp.BeginConnect("127.0.0.1", $port, $null, $null)
            if ($iar.AsyncWaitHandle.WaitOne(350, $false) -and $tcp.Connected) {
                $tcp.Close()
                return "http://127.0.0.1:$port"
            }
            $tcp.Close()
        } catch {}
    }
    return $null
}

function Invoke-GH {
    param(
        [string]$Uri,
        [string]$Method = "Get",
        [hashtable]$Headers,
        [string]$Body = $null,
        [string]$ProxyUrl = $null
    )
    $params = @{
        Uri         = $Uri
        Method      = $Method
        Headers     = $Headers
        TimeoutSec  = 30
        ErrorAction = "Stop"
    }
    if ($ProxyUrl) {
        $params["Proxy"] = $ProxyUrl
    }
    if ($Body) {
        $params["Body"] = [System.Text.Encoding]::UTF8.GetBytes($Body)
        $params["ContentType"] = "application/json; charset=utf-8"
    }
    return Invoke-RestMethod @params
}

# Build GUI Form
$Form = New-Object System.Windows.Forms.Form
$Form.Text = "Clash V-Ninja iOS 2.0 一键打包 IPA 工具 (自动走本机 6789 代理)"
$Form.Size = New-Object System.Drawing.Size(640, 520)
$Form.StartPosition = "CenterScreen"
$Form.FormBorderStyle = "FixedDialog"
$Form.MaximizeBox = $false
$Form.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", 9.5)

$LblStep1 = New-Object System.Windows.Forms.Label
$LblStep1.Text = "第 1 步：点击下方按钮打开 GitHub 网页，拉到最底部点绿色【Generate token】复制 ghp_ 开头的代码："
$LblStep1.Location = New-Object System.Drawing.Point(18, 16)
$LblStep1.Size = New-Object System.Drawing.Size(590, 24)
$Form.Controls.Add($LblStep1)

$BtnOpenGH = New-Object System.Windows.Forms.Button
$BtnOpenGH.Text = "① 点此在 Chrome 打开 GitHub 授权码生成页（权限已自动勾选）"
$BtnOpenGH.Location = New-Object System.Drawing.Point(18, 44)
$BtnOpenGH.Size = New-Object System.Drawing.Size(588, 36)
$BtnOpenGH.BackColor = [System.Drawing.Color]::FromArgb(235, 245, 255)
$BtnOpenGH.Add_Click({
    $url = "https://github.com/settings/tokens/new?scopes=repo,workflow&description=ClashVNinja-iOS-2.0"
    $chrome = "C:\Program Files\Google\Chrome\Application\chrome.exe"
    if (Test-Path $chrome) {
        Start-Process $chrome $url
    } else {
        Start-Process $url
    }
})
$Form.Controls.Add($BtnOpenGH)

$LblStep2 = New-Object System.Windows.Forms.Label
$LblStep2.Text = "第 2 步：在下方输入框按 Ctrl+V 粘贴刚才复制的 ghp_... 授权码："
$LblStep2.Location = New-Object System.Drawing.Point(18, 92)
$LblStep2.Size = New-Object System.Drawing.Size(588, 22)
$Form.Controls.Add($LblStep2)

$TxtToken = New-Object System.Windows.Forms.TextBox
$TxtToken.Location = New-Object System.Drawing.Point(18, 118)
$TxtToken.Size = New-Object System.Drawing.Size(588, 28)
$Form.Controls.Add($TxtToken)

$BtnBuild = New-Object System.Windows.Forms.Button
$BtnBuild.Text = "② 开始一键上传并云端编译 .ipa 安装包（约 6~8 分钟）"
$BtnBuild.Location = New-Object System.Drawing.Point(18, 156)
$BtnBuild.Size = New-Object System.Drawing.Size(588, 40)
$BtnBuild.BackColor = [System.Drawing.Color]::FromArgb(24, 119, 242)
$BtnBuild.ForeColor = [System.Drawing.Color]::White
$Form.Controls.Add($BtnBuild)

$TxtLog = New-Object System.Windows.Forms.TextBox
$TxtLog.Multiline = $true
$TxtLog.ScrollBars = "Vertical"
$TxtLog.ReadOnly = $true
$TxtLog.Location = New-Object System.Drawing.Point(18, 208)
$TxtLog.Size = New-Object System.Drawing.Size(588, 210)
$TxtLog.BackColor = [System.Drawing.Color]::FromArgb(20, 24, 30)
$TxtLog.ForeColor = [System.Drawing.Color]::FromArgb(215, 230, 245)
$TxtLog.Font = New-Object System.Drawing.Font("Consolas", 9.5)
$Form.Controls.Add($TxtLog)

$BtnCopy = New-Object System.Windows.Forms.Button
$BtnCopy.Text = "编译完成后点此复制手机 .ipa 下载直链"
$BtnCopy.Location = New-Object System.Drawing.Point(18, 428)
$BtnCopy.Size = New-Object System.Drawing.Size(588, 36)
$BtnCopy.Enabled = $false
$Form.Controls.Add($BtnCopy)

$script:FinalIpaUrl = ""
$BtnCopy.Add_Click({
    if ($script:FinalIpaUrl) {
        [System.Windows.Forms.Clipboard]::SetText($script:FinalIpaUrl)
        [System.Windows.Forms.MessageBox]::Show("已复制 IPA 下载直链！直接发到手机微信即可在 Safari / BariStore 下载安装：`n`n$($script:FinalIpaUrl)", "复制成功")
    }
})

function Append-Log([string]$msg) {
    $ts = (Get-Date).ToString("HH:mm:ss")
    $TxtLog.AppendText("[$ts] $msg`r`n")
    $TxtLog.SelectionStart = $TxtLog.Text.Length
    $TxtLog.ScrollToCaret()
    [System.Windows.Forms.Application]::DoEvents()
}

$DetectedProxy = Detect-LocalProxy
if ($DetectedProxy) {
    Append-Log "已自动识别本机 Clash V-Ninja 代理端口: $DetectedProxy"
} else {
    Append-Log "提示: 未检测到本地 6789/7890 端口，将尝试直接连接 GitHub。"
}

$BtnBuild.Add_Click({
    $Token = $TxtToken.Text.Trim()
    if ([string]::IsNullOrWhiteSpace($Token)) {
        [System.Windows.Forms.MessageBox]::Show("请先在第 2 步输入框粘贴 ghp_ 开头的 GitHub Token！", "提示")
        return
    }

    $BtnBuild.Enabled = $false
    $ProxyUrl = Detect-LocalProxy

    $Headers = @{
        "Authorization"        = "Bearer $Token"
        "Accept"               = "application/vnd.github+json"
        "X-GitHub-Api-Version" = "2022-11-28"
        "User-Agent"           = "ClashVNinja-Deployer"
    }

    try {
        Append-Log "正在通过 $($ProxyUrl) 验证 GitHub 账号..."
        $User = Invoke-GH -Uri "https://api.github.com/user" -Headers $Headers -ProxyUrl $ProxyUrl
        $Owner = $User.login
        Append-Log "验证成功！GitHub 账号: $Owner"

        $Repo = $null
        try {
            $Repo = Invoke-GH -Uri "https://api.github.com/repos/$Owner/$RepoName" -Headers $Headers -ProxyUrl $ProxyUrl
            Append-Log "找到已有仓库 $Owner/$RepoName ，准备同步最新 2.0 源码..."
        } catch {
            Append-Log "正在自动创建云端编译仓库 $Owner/$RepoName ..."
            $CreateBody = @{
                name        = $RepoName
                description = "Clash V-Ninja iOS 2.0 Native Ninja + Static SOCKS5 Relay"
                private     = $false
                auto_init   = $true
            } | ConvertTo-Json
            $Repo = Invoke-GH -Uri "https://api.github.com/user/repos" -Method "Post" -Headers $Headers -Body $CreateBody -ProxyUrl $ProxyUrl
            Start-Sleep -Seconds 3
        }

        $Branch = if ($Repo.default_branch) { $Repo.default_branch } else { "main" }
        $RefInfo = Invoke-GH -Uri "https://api.github.com/repos/$Owner/$RepoName/git/ref/heads/$Branch" -Headers $Headers -ProxyUrl $ProxyUrl
        $BaseCommitSha = $RefInfo.object.sha

        $AllFiles = Get-ChildItem -Path $ProjectRoot -Recurse -File | Where-Object {
            $rel = $_.FullName.Substring($ProjectRoot.Length + 1).Replace('\', '/')
            -not ($rel.StartsWith(".git/") -or $rel.EndsWith(".bat"))
        }

        $TreeItems = @()
        $Idx = 0
        foreach ($File in $AllFiles) {
            $Idx++
            $RelPath = $File.FullName.Substring($ProjectRoot.Length + 1).Replace('\', '/')
            $RawBytes = [System.IO.File]::ReadAllBytes($File.FullName)
            if ($File.Extension -in @(".sh", ".yml", ".yaml", ".go", ".swift", ".h", ".m", ".plist", ".entitlements", ".md", ".gitattributes")) {
                $Text = [System.Text.Encoding]::UTF8.GetString($RawBytes) -replace "`r`n", "`n"
                $RawBytes = (New-Object System.Text.UTF8Encoding($false)).GetBytes($Text)
            }
            $BlobBody = @{
                content  = [Convert]::ToBase64String($RawBytes)
                encoding = "base64"
            } | ConvertTo-Json
            $Blob = Invoke-GH -Uri "https://api.github.com/repos/$Owner/$RepoName/git/blobs" -Method "Post" -Headers $Headers -Body $BlobBody -ProxyUrl $ProxyUrl
            $Mode = if ($RelPath -eq "scripts/build-core-ios.sh") { "100755" } else { "100644" }
            $TreeItems += @{ path = $RelPath; mode = $Mode; type = "blob"; sha = $Blob.sha }
            Append-Log "[$Idx/$($AllFiles.Count)] 已上传 $RelPath"
        }

        $NewTree = Invoke-GH -Uri "https://api.github.com/repos/$Owner/$RepoName/git/trees" -Method "Post" -Headers $Headers -Body (@{ tree = $TreeItems } | ConvertTo-Json -Depth 5) -ProxyUrl $ProxyUrl
        $NewCommit = Invoke-GH -Uri "https://api.github.com/repos/$Owner/$RepoName/git/commits" -Method "Post" -Headers $Headers -Body (@{ message = "Build Clash V-Ninja iOS 2.0 IPA"; tree = $NewTree.sha; parents = @($BaseCommitSha) } | ConvertTo-Json) -ProxyUrl $ProxyUrl
        Invoke-GH -Uri "https://api.github.com/repos/$Owner/$RepoName/git/refs/heads/$Branch" -Method "Patch" -Headers $Headers -Body (@{ sha = $NewCommit.sha; force = $true } | ConvertTo-Json) -ProxyUrl $ProxyUrl | Out-Null

        Append-Log "源码上传完成！正在唤醒云端 macOS 15 + Xcode 16 编译机..."
        Start-Sleep -Seconds 4
        try {
            $Runs = Invoke-GH -Uri "https://api.github.com/repos/$Owner/$RepoName/actions/runs?per_page=1" -Headers $Headers -ProxyUrl $ProxyUrl
            if ($Runs.total_count -eq 0 -or $Runs.workflow_runs[0].head_sha -ne $NewCommit.sha) {
                Invoke-GH -Uri "https://api.github.com/repos/$Owner/$RepoName/actions/workflows/build-ipa.yml/dispatches" -Method "Post" -Headers $Headers -Body (@{ ref = $Branch } | ConvertTo-Json) -ProxyUrl $ProxyUrl | Out-Null
            }
        } catch {}

        $DirectIpaURL = "https://github.com/$Owner/$RepoName/releases/download/latest-ipa/ClashVNinja-BariStore-LiveContainer.ipa"
        Append-Log "云端开始编译 IPA（全程约 6 ~ 8 分钟，请保持本窗口开启）..."

        $StartTime = Get-Date
        while ($Form.Visible) {
            for ($w = 0; $w -lt 120; $w++) {
                Start-Sleep -Milliseconds 100
                [System.Windows.Forms.Application]::DoEvents()
            }
            $Elapsed = [int]((Get-Date) - $StartTime).TotalSeconds
            try {
                $Runs = Invoke-GH -Uri "https://api.github.com/repos/$Owner/$RepoName/actions/runs?per_page=1" -Headers $Headers -ProxyUrl $ProxyUrl
                if ($Runs.workflow_runs.Count -gt 0) {
                    $Run = $Runs.workflow_runs[0]
                    Append-Log "编译中 (已用时 ${Elapsed}秒) -> 状态: $($Run.status) $($Run.conclusion)"
                    if ($Run.status -eq "completed") {
                        if ($Run.conclusion -eq "success") {
                            $script:FinalIpaUrl = $DirectIpaURL
                            [System.Windows.Forms.Clipboard]::SetText($DirectIpaURL)
                            $BtnCopy.Enabled = $true
                            $BtnCopy.BackColor = [System.Drawing.Color]::FromArgb(34, 160, 90)
                            $BtnCopy.ForeColor = [System.Drawing.Color]::White
                            Append-Log "🎉 编译成功！手机 .ipa 直链已自动复制到剪贴板："
                            Append-Log $DirectIpaURL
                            Start-Process "https://github.com/$Owner/$RepoName/releases/tag/latest-ipa"
                            [System.Windows.Forms.MessageBox]::Show("🎉 IPA 编译成功！下载直链已自动复制到你的剪贴板，现在直接去微信粘贴发给手机即可！", "编译成功")
                        } else {
                            Append-Log "❌ 编译未通过，正在打开错误日志页面：$($Run.html_url)"
                            Start-Process $Run.html_url
                            $BtnBuild.Enabled = $true
                        }
                        break
                    }
                }
            } catch {
                Append-Log "等待云端进度响应 (${Elapsed}秒)..."
            }
        }
    } catch {
        Append-Log "❌ 出错: $($_.Exception.Message)"
        [System.Windows.Forms.MessageBox]::Show("部署出错：$($_.Exception.Message)", "错误")
        $BtnBuild.Enabled = $true
    }
})

[void]$Form.ShowDialog()

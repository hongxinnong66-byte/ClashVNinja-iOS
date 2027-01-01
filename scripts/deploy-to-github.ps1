# encoding: utf-8
$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$ProjectRoot = Split-Path -Parent $PSScriptRoot
$RepoName = "ClashVNinja-iOS"

Write-Host "==============================================================" -ForegroundColor Cyan
Write-Host "   Clash V-Ninja iOS 一键云端编译 IPA 部署助手 (免安装 Git/Xcode)" -ForegroundColor Cyan
Write-Host "   专门适配苹果手机 BariStore 直链安装 & LiveContainer 容器运行" -ForegroundColor Cyan
Write-Host "==============================================================" -ForegroundColor Cyan
Write-Host ""
Write-Host "【第 1 步】获取 GitHub 授权码 (Token)：" -ForegroundColor Yellow
Write-Host "  1. 按回车键将自动在浏览器打开 GitHub Token 生成页面（需登录你的 GitHub 账号）"
Write-Host "  2. 页面上的 'repo' 和 'workflow' 权限已经自动帮你打好勾了！"
Write-Host "  3. 直接滑到网页最底部，点击绿色按钮 [Generate token]"
Write-Host "  4. 复制生成的 ghp_ 开头的字符串，粘贴回本窗口"
Write-Host ""
$openChoice = Read-Host "直接按 [回车键] 打开浏览器获取 Token（如手头已有 Token 请输入 n 跳过）"
if ($openChoice -ne "n" -and $openChoice -ne "N") {
    Start-Process "https://github.com/settings/tokens/new?scopes=repo,workflow&description=ClashVNinja-iOS-Builder"
}

Write-Host ""
$Token = (Read-Host "请在此右键粘贴你的 GitHub Token (ghp_...) 并按回车").Trim()
if ([string]::IsNullOrWhiteSpace($Token)) {
    Write-Host "错误：Token 不能为空！" -ForegroundColor Red
    Read-Host "按回车退出"
    exit 1
}

$Headers = @{
    "Authorization"        = "Bearer $Token"
    "Accept"               = "application/vnd.github+json"
    "X-GitHub-Api-Version" = "2022-11-28"
    "User-Agent"           = "ClashVNinja-Deployer"
}

Write-Host ""
Write-Host "==> 正在验证 GitHub 账号..." -ForegroundColor Cyan
try {
    $User = Invoke-RestMethod -Uri "https://api.github.com/user" -Headers $Headers -Method Get
} catch {
    Write-Host "验证失败：Token 无效或网络无法连接 api.github.com（请确保电脑端 Clash V-Ninja 处于开启状态）。" -ForegroundColor Red
    Write-Host $_.Exception.Message -ForegroundColor Red
    Read-Host "按回车退出"
    exit 1
}

$Owner = $User.login
Write-Host "    登录成功！GitHub 用户名: $Owner" -ForegroundColor Green

Write-Host "==> 正在准备云端编译仓库 $Owner/$RepoName ..." -ForegroundColor Cyan
$Repo = $null
try {
    $Repo = Invoke-RestMethod -Uri "https://api.github.com/repos/$Owner/$RepoName" -Headers $Headers -Method Get
    Write-Host "    检测到已存在仓库 $Owner/$RepoName，将直接更新代码。" -ForegroundColor Green
} catch {
    $CreateBody = @{
        name        = $RepoName
        description = "Clash V-Ninja iOS Static Residential SOCKS5 Relay Client"
        private     = $false
        auto_init   = $true
    } | ConvertTo-Json
    $Repo = Invoke-RestMethod -Uri "https://api.github.com/user/repos" -Headers $Headers -Method Post -Body $CreateBody -ContentType "application/json; charset=utf-8"
    Write-Host "    成功创建公开仓库（免费享有苹果 macOS 云端编译额度）！" -ForegroundColor Green
    Start-Sleep -Seconds 3
}

$Branch = if ($Repo.default_branch) { $Repo.default_branch } else { "main" }
$RefInfo = Invoke-RestMethod -Uri "https://api.github.com/repos/$Owner/$RepoName/git/ref/heads/$Branch" -Headers $Headers -Method Get
$BaseCommitSha = $RefInfo.object.sha

Write-Host "==> 正在上传 iOS 工程源码到 GitHub..." -ForegroundColor Cyan
$AllFiles = Get-ChildItem -Path $ProjectRoot -Recurse -File | Where-Object {
    $rel = $_.FullName.Substring($ProjectRoot.Length + 1).Replace('\', '/')
    -not ($rel.StartsWith(".git/") -or $rel.EndsWith(".bat"))
}

$TreeItems = @()
$Count = 0
foreach ($File in $AllFiles) {
    $Count++
    $RelPath = $File.FullName.Substring($ProjectRoot.Length + 1).Replace('\', '/')
    $RawBytes = [System.IO.File]::ReadAllBytes($File.FullName)

    # Ensure LF line endings for scripts, Go, Swift, YAML, plist files
    if ($File.Extension -in @(".sh", ".yml", ".yaml", ".go", ".swift", ".h", ".m", ".plist", ".entitlements", ".md", ".gitattributes")) {
        $Text = [System.Text.Encoding]::UTF8.GetString($RawBytes) -replace "`r`n", "`n"
        $RawBytes = (New-Object System.Text.UTF8Encoding($false)).GetBytes($Text)
    }

    $Base64 = [Convert]::ToBase64String($RawBytes)
    $BlobBody = @{
        content  = $Base64
        encoding = "base64"
    } | ConvertTo-Json
    $Blob = Invoke-RestMethod -Uri "https://api.github.com/repos/$Owner/$RepoName/git/blobs" -Headers $Headers -Method Post -Body $BlobBody -ContentType "application/json; charset=utf-8"

    $Mode = if ($RelPath -eq "scripts/build-core-ios.sh") { "100755" } else { "100644" }
    $TreeItems += @{
        path = $RelPath
        mode = $Mode
        type = "blob"
        sha  = $Blob.sha
    }
    Write-Host "    [$Count/$($AllFiles.Count)] 已上传 $RelPath"
}

$TreeBody = @{ tree = $TreeItems } | ConvertTo-Json -Depth 5
$NewTree = Invoke-RestMethod -Uri "https://api.github.com/repos/$Owner/$RepoName/git/trees" -Headers $Headers -Method Post -Body $TreeBody -ContentType "application/json; charset=utf-8"

$CommitBody = @{
    message = "Build Clash V-Ninja iOS IPA for BariStore & LiveContainer"
    tree    = $NewTree.sha
    parents = @($BaseCommitSha)
} | ConvertTo-Json
$NewCommit = Invoke-RestMethod -Uri "https://api.github.com/repos/$Owner/$RepoName/git/commits" -Headers $Headers -Method Post -Body $CommitBody -ContentType "application/json; charset=utf-8"

$RefBody = @{ sha = $NewCommit.sha; force = $true } | ConvertTo-Json
Invoke-RestMethod -Uri "https://api.github.com/repos/$Owner/$RepoName/git/refs/heads/$Branch" -Headers $Headers -Method Patch -Body $RefBody -ContentType "application/json; charset=utf-8" | Out-Null

Write-Host "==> 源码上传完毕！正在启动云端 macOS Xcode 16 自动打包任务..." -ForegroundColor Green
Start-Sleep -Seconds 4

try {
    $Runs = Invoke-RestMethod -Uri "https://api.github.com/repos/$Owner/$RepoName/actions/runs?per_page=1" -Headers $Headers -Method Get
    if ($Runs.total_count -eq 0 -or $Runs.workflow_runs[0].head_sha -ne $NewCommit.sha) {
        $DispatchBody = @{ ref = $Branch } | ConvertTo-Json
        Invoke-RestMethod -Uri "https://api.github.com/repos/$Owner/$RepoName/actions/workflows/build-ipa.yml/dispatches" -Headers $Headers -Method Post -Body $DispatchBody -ContentType "application/json; charset=utf-8" | Out-Null
    }
} catch {}

$ActionsURL = "https://github.com/$Owner/$RepoName/actions"
$DirectIpaURL = "https://github.com/$Owner/$RepoName/releases/download/latest-ipa/ClashVNinja-BariStore-LiveContainer.ipa"

Write-Host ""
Write-Host "==============================================================" -ForegroundColor Cyan
Write-Host "  云端苹果编译机已开始打包 IPA（全程约需 5 ~ 7 分钟）" -ForegroundColor Yellow
Write-Host "  编译进度页面: $ActionsURL"
Write-Host "==============================================================" -ForegroundColor Cyan

$StartTime = Get-Date
while ($true) {
    Start-Sleep -Seconds 15
    $Elapsed = [int]((Get-Date) - $StartTime).TotalSeconds
    try {
        $Runs = Invoke-RestMethod -Uri "https://api.github.com/repos/$Owner/$RepoName/actions/runs?per_page=1" -Headers $Headers -Method Get
        if ($Runs.workflow_runs.Count -gt 0) {
            $Run = $Runs.workflow_runs[0]
            Write-Host ("  [已耗时 {0} 秒] 当前状态: {1} {2}" -f $Elapsed, $Run.status, $Run.conclusion) -ForegroundColor Gray
            if ($Run.status -eq "completed") {
                if ($Run.conclusion -eq "success") {
                    Set-Clipboard -Value $DirectIpaURL
                    Write-Host ""
                    Write-Host "🎉 编译成功！！IPA 直链已自动复制到你的电脑剪贴板：" -ForegroundColor Green
                    Write-Host ""
                    Write-Host "  $DirectIpaURL" -ForegroundColor Yellow
                    Write-Host ""
                    Write-Host "现在只需把这个链接通过微信/备忘录发到你的苹果手机：" -ForegroundColor Cyan
                    Write-Host "  • 在 BariStore 中粘贴该 HTTPS 链接即可直接签名安装；"
                    Write-Host "  • 或用手机 Safari 下载该 .ipa 文件后，在 LiveContainer 点右上角 [+] 导入即可！"
                    Start-Process "https://github.com/$Owner/$RepoName/releases/tag/latest-ipa"
                } else {
                    Write-Host "编译未通过，请打开以下链接查看日志：$($Run.html_url)" -ForegroundColor Red
                    Start-Process $Run.html_url
                }
                break
            }
        }
    } catch {
        Write-Host "  [已耗时 $Elapsed 秒] 等待获取进度..." -ForegroundColor DarkGray
    }
}

Write-Host ""
Read-Host "按回车键关闭窗口"

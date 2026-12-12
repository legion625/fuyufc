<#
.SYNOPSIS
  把 Edge Function（supabase/functions/team-auth）部署到指定環境的 Supabase 專案。

.DESCRIPTION
  - Project ID 讀取 deployment/<環境>/.env 的 VITE_SUPABASE_URL
  - JWT 驗證等設定讀取 supabase/config.toml（verify_jwt = false）
  - 使用 Supabase CLI（npx supabase），以 --use-api 由 Supabase 伺服器打包，不需要 Docker
  - 第一次使用時若尚未登入，會自動開啟瀏覽器請你授權（只要一次）
  - 部署前一律要求輸入 yes 確認（正式區另外顯示警告）

.EXAMPLE
  在檔案總管對本檔按右鍵「用 PowerShell 執行」，依提示選擇環境（最簡單）
  npm run fn:deploy -- -Env default
  npm run fn:deploy -- -Env release
#>
param(
  # 對應 deployment/ 底下的資料夾名稱
  [ValidateSet('default', 'release')]
  [string]$Env,

  # 要部署的 function 名稱（supabase/functions/ 底下的資料夾）
  [string]$Function = 'team-auth'
)

$ErrorActionPreference = 'Stop'
$deploymentDir = $PSScriptRoot
$repoRoot = Split-Path $deploymentDir -Parent

$interactive = -not $Env
function Wait-IfInteractive { if ($interactive) { Write-Host ''; Read-Host '按 Enter 關閉視窗' | Out-Null } }

function Get-ProjectRef([string]$envName) {
  $file = Join-Path $deploymentDir "$envName\.env"
  if (-not (Test-Path $file)) { throw "找不到設定檔：$file" }
  foreach ($line in [System.IO.File]::ReadAllLines($file, [System.Text.Encoding]::UTF8)) {
    if ($line -match '^\s*VITE_SUPABASE_URL\s*=\s*"?https://([a-z0-9]+)\.supabase\.co') { return $Matches[1] }
  }
  throw "$file 的 VITE_SUPABASE_URL 不存在或格式不正確，應為 https://<Project ID>.supabase.co"
}

# 執行 Supabase CLI，畫面照常顯示輸出，同時回傳輸出內容與結束代碼
# 注意：Windows PowerShell 5.1 會把外部程式的 stderr 當成錯誤，搭配 Stop 會直接中斷，
# 所以這裡暫時改成 Continue，改以結束代碼判斷成敗
function Invoke-Supabase([string[]]$cliArgs) {
  $prev = $ErrorActionPreference
  $ErrorActionPreference = 'Continue'
  try {
    $output = & npx.cmd --yes supabase@3 @cliArgs 2>&1 | ForEach-Object { $s = "$_"; Write-Host $s; $s }
    $code = $LASTEXITCODE
  }
  finally { $ErrorActionPreference = $prev }
  return @{ ExitCode = $code; Output = ($output -join "`n") }
}

try {
  if ($interactive) {
    Write-Host ''
    Write-Host "要把 Edge Function「$Function」部署到哪一個環境？" -ForegroundColor Cyan
    Write-Host '  1. default（開發區，deployment\default\.env）'
    Write-Host '  2. release（正式區，deployment\release\.env）'
    switch (Read-Host '請輸入 1 或 2') {
      '1' { $Env = 'default' }
      '2' { $Env = 'release' }
      default { Write-Host '輸入錯誤，已取消。' -ForegroundColor Red; Wait-IfInteractive; return }
    }
  }

  $ref = Get-ProjectRef $Env
  $functionDir = Join-Path $repoRoot "supabase\functions\$Function"
  if (-not (Test-Path $functionDir)) { throw "找不到 function 原始碼：$functionDir" }

  Write-Host ''
  Write-Host "部署 Edge Function「$Function」" -ForegroundColor Cyan
  Write-Host "  環境：$Env（$ref）"
  Write-Host "  原始碼：$functionDir"
  Write-Host ''

  # 兩個環境都要確認，正式區另外加上警告
  if ($Env -eq 'release') {
    Write-Host '⚠️ 這會更新正式區（家長正在使用的網站）。' -ForegroundColor Red
  }
  $confirm = Read-Host "確定要部署到 $Env（$ref）嗎？請輸入 yes"
  if ($confirm -ne 'yes') { Write-Host '已取消。' -ForegroundColor Yellow; Wait-IfInteractive; return }

  Push-Location $repoRoot
  try {
    # --yes：確認已由本腳本處理（正式區要輸入 yes），CLI 本身不再詢問
    $deployArgs = @('functions', 'deploy', $Function, "--remote=$ref", '--use-api', '--yes')
    $r = Invoke-Supabase $deployArgs
    # 尚未登入 → 登入後再試一次
    if ($r.ExitCode -ne 0 -and $r.Output -match 'access token|supabase login|not logged in') {
      Write-Host ''
      Write-Host '尚未登入 Supabase CLI（只需要做一次）：' -ForegroundColor Yellow
      Write-Host '  1. 到 https://supabase.com/dashboard/account/tokens'
      Write-Host '  2. 按 Generate new token，名稱填 fuyufc-cli，產生後複製（只會顯示一次，請另存一份）'
      Write-Host '  3. 回到這裡貼上（按滑鼠右鍵即可貼上，畫面不會顯示），按 Enter'
      $secureToken = Read-Host 'Access Token' -AsSecureString
      $tb = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secureToken)
      $ErrorActionPreference = 'Continue'
      try {
        $token = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($tb)
        if (-not $token) { throw '沒有輸入 token。' }
        & npx.cmd --yes supabase@3 login --token $token
        $loginCode = $LASTEXITCODE
      }
      finally {
        [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($tb)
        $token = $null
        $ErrorActionPreference = 'Stop'
      }
      if ($loginCode -ne 0) { throw '登入失敗，請確認 token 是否正確。' }
      $r = Invoke-Supabase $deployArgs
    }
    if ($r.ExitCode -ne 0) { throw "部署失敗（結束代碼 $($r.ExitCode)），請看上方訊息。" }
  }
  finally { Pop-Location }

  Write-Host ''
  Write-Host "部署完成：https://$ref.supabase.co/functions/v1/$Function" -ForegroundColor Green
}
catch {
  Write-Host ''
  Write-Host "失敗：$($_.Exception.Message)" -ForegroundColor Red
  if (-not $interactive) { throw }
}
Wait-IfInteractive

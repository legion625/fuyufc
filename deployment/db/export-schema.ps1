<#
.SYNOPSIS
  匯出 Supabase 資料庫的完整結構（public schema，只有結構、不含資料）。

.DESCRIPTION
  使用 pg_dump 匯出 table、index、constraint、function、trigger、policy、grant，
  並自動調整成「可以直接在 Supabase 新專案的 SQL Editor 執行」的版本：
    - 移除 public schema 本身的建立／擁有者／註解（Supabase 已內建，執行會報錯）
    - 移除 supabase_admin 的預設權限設定（一般帳號無權修改，且為 Supabase 預設值）
    - 移除匯出時間，讓結構沒變時 Git 不會顯示差異
    - 整份包在 BEGIN / COMMIT 交易裡，中途出錯會整個取消

  連線資訊讀取 deployment/<環境>/.env：
    - VITE_SUPABASE_URL  → 取出 Project ID（https://<Project ID>.supabase.co）
    - SUPABASE_DB_HOST   → Session pooler 的主機
  密碼在執行時輸入，不會寫進任何檔案。

.EXAMPLE
  在檔案總管對本檔按右鍵「用 PowerShell 執行」，依提示選擇環境（最簡單）
  npm run db:export -- -Env default
  npm run db:export -- -Env release
  npm run db:export -- -Env release -Output deployment\db\create_stmt.release.sql   # 比對用

.EXAMPLE
  # 不連線，只把既有的 pg_dump／pgAdmin 匯出檔整理成標準格式
  npm run db:export -- -FromFile D:\某處\dump.sql
#>
param(
  # 對應 deployment/ 底下的資料夾名稱
  [ValidateSet('default', 'release')]
  [string]$Env,

  # 輸出檔案，預設 deployment\db\create_stmt.sql（與本腳本同一個資料夾）
  [string]$Output,

  # 不連線，改為整理既有的匯出檔
  [string]$FromFile
)

$ErrorActionPreference = 'Stop'

$deploymentDir = Split-Path $PSScriptRoot -Parent

# 讀取 deployment/<環境>/.env，取得連線資訊
function Get-DbConfig([string]$envName) {
  $file = Join-Path $deploymentDir "$envName\.env"
  if (-not (Test-Path $file)) { throw "找不到設定檔：$file" }
  $vars = @{}
  foreach ($line in [System.IO.File]::ReadAllLines($file, [System.Text.Encoding]::UTF8)) {
    if ($line -match '^\s*([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.*?)\s*$') { $vars[$Matches[1]] = $Matches[2].Trim('"', "'") }
  }
  if ($vars['VITE_SUPABASE_URL'] -notmatch '^https://([a-z0-9]+)\.supabase\.co') {
    throw "$file 的 VITE_SUPABASE_URL 格式不正確，應為 https://<Project ID>.supabase.co"
  }
  $ref = $Matches[1]
  if (-not $vars['SUPABASE_DB_HOST']) {
    throw "$file 缺少 SUPABASE_DB_HOST（Supabase → Connect → Direct → Session pooler 的 host）"
  }
  return @{ Label = "$envName（$ref）"; Ref = $ref; DbHost = $vars['SUPABASE_DB_HOST']; File = $file }
}

if (-not $Output) { $Output = Join-Path $PSScriptRoot 'create_stmt.sql' }
if (-not [System.IO.Path]::IsPathRooted($Output)) { $Output = Join-Path (Get-Location) $Output }

function Find-PgDump {
  if ($env:PG_DUMP -and (Test-Path $env:PG_DUMP)) { return $env:PG_DUMP }
  $cmd = Get-Command pg_dump -ErrorAction SilentlyContinue
  if ($cmd) { return $cmd.Source }
  $candidates = @("$env:LOCALAPPDATA\Programs\pgAdmin 4\runtime\pg_dump.exe")
  $candidates += Get-ChildItem "$env:ProgramFiles\PostgreSQL\*\bin\pg_dump.exe" -ErrorAction SilentlyContinue |
    Sort-Object FullName -Descending | ForEach-Object { $_.FullName }
  foreach ($c in $candidates) { if ($c -and (Test-Path $c)) { return $c } }
  throw '找不到 pg_dump。請安裝 pgAdmin 4，或設定環境變數 PG_DUMP 指向 pg_dump.exe。'
}

# 把 pg_dump 的原始輸出整理成可在 Supabase SQL Editor 執行的版本
function Convert-Dump([string[]]$lines, [string]$sourceLabel) {
  $skipPatterns = @(
    '^-- (Started|Completed) on ',
    '^-- TOC entry ',
    '^-- Dependencies: ',
    '^CREATE SCHEMA public;',
    '^ALTER SCHEMA public OWNER TO ',
    '^COMMENT ON SCHEMA public IS ',
    '^ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin ',
    # Supabase 新版 PostgreSQL（17.12 起）在欄位上記的內部版本標記，標準 PostgreSQL 不認得，重建時會出錯
    '^ALTER TABLE ONLY \S+ ALTER COLUMN \S+ SET \(pg_attver='
  )
  $body = foreach ($line in $lines) {
    $skip = $false
    foreach ($p in $skipPatterns) { if ($line -match $p) { $skip = $true; break } }
    if (-not $skip) { $line }
  }
  # 連續空行壓成最多兩行
  $out = New-Object System.Collections.Generic.List[string]
  $blank = 0
  foreach ($line in $body) {
    if ($line.Trim() -eq '') { $blank++; if ($blank -gt 2) { continue } } else { $blank = 0 }
    $out.Add($line.TrimEnd())
  }
  $header = @(
    '-- ============================================================',
    '-- FUYU FC 資料庫結構（public schema，只有結構、不含資料）',
    "-- 來源：$sourceLabel",
    '-- 產生方式：deployment/db/export-schema.ps1（請勿手動修改，重新匯出即可）',
    '-- 用途：在全新的 Supabase 專案 SQL Editor 執行，建立完整結構',
    '-- ============================================================',
    '',
    'BEGIN;',
    ''
  )
  return $header + $out + @('', 'COMMIT;', '')
}

function Write-Utf8NoBom([string]$path, [string[]]$lines) {
  $dir = Split-Path $path -Parent
  if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir | Out-Null }
  [System.IO.File]::WriteAllText($path, ($lines -join "`n"), (New-Object System.Text.UTF8Encoding($false)))
}

# ---- 模式一：整理既有檔案 ----
if ($FromFile) {
  $raw = [System.IO.File]::ReadAllLines((Resolve-Path $FromFile), [System.Text.Encoding]::UTF8)
  $result = Convert-Dump $raw "既有匯出檔 $(Split-Path $FromFile -Leaf)"
  Write-Utf8NoBom $Output $result
  Write-Host "已整理完成：$Output" -ForegroundColor Green
  return
}

# ---- 模式二：連線匯出 ----
# 沒指定環境（例如在檔案總管按右鍵「用 PowerShell 執行」）→ 互動式詢問，結束時停住等按 Enter
$interactive = -not $Env
function Wait-IfInteractive { if ($interactive) { Write-Host ''; Read-Host '按 Enter 關閉視窗' | Out-Null } }

if ($interactive) {
  Write-Host ''
  Write-Host '要匯出哪一個資料庫？' -ForegroundColor Cyan
  Write-Host '  1. default（開發區，deployment\default\.env）'
  Write-Host '  2. release（正式區，deployment\release\.env）'
  $choice = Read-Host '請輸入 1 或 2'
  switch ($choice) {
    '1' { $Env = 'default' }
    '2' { $Env = 'release' }
    default { Write-Host '輸入錯誤，已取消。' -ForegroundColor Red; Wait-IfInteractive; return }
  }
}
try {
  $p = Get-DbConfig $Env
  $pgDump = Find-PgDump
}
catch {
  Write-Host $_.Exception.Message -ForegroundColor Red
  Wait-IfInteractive
  if ($interactive) { return } else { throw }
}

Write-Host ''
Write-Host "匯出 $($p.Label) 的資料庫結構" -ForegroundColor Cyan
Write-Host "  設定：$($p.File)"
Write-Host "  主機：$($p.DbHost)"
Write-Host "  輸出：$Output"
Write-Host "  工具：$pgDump"
Write-Host ''

$secure = Read-Host "請輸入 $($p.Label) 的資料庫密碼" -AsSecureString
$bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
$tmp = [System.IO.Path]::GetTempFileName()
try {
  $env:PGPASSWORD = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
  $env:PGSSLMODE = 'require'
  & $pgDump --host $p.DbHost --port 5432 --username "postgres.$($p.Ref)" --dbname postgres `
            --schema-only --schema=public --encoding=UTF8 --file $tmp
  if ($LASTEXITCODE -ne 0) { throw "pg_dump 失敗（結束代碼 $LASTEXITCODE），請確認密碼與網路連線。" }

  $raw = [System.IO.File]::ReadAllLines($tmp, [System.Text.Encoding]::UTF8)
  $result = Convert-Dump $raw $p.Label
  Write-Utf8NoBom $Output $result
  Write-Host ''
  Write-Host "匯出完成：$Output" -ForegroundColor Green
}
catch {
  Write-Host ''
  Write-Host "匯出失敗：$($_.Exception.Message)" -ForegroundColor Red
  if (-not $interactive) { throw }
}
finally {
  [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
  Remove-Item Env:PGPASSWORD -ErrorAction SilentlyContinue
  Remove-Item Env:PGSSLMODE -ErrorAction SilentlyContinue
  Remove-Item $tmp -ErrorAction SilentlyContinue
  Wait-IfInteractive
}

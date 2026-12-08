# HarbourCatch - one-click setup: database, all SQL scripts, then Metabase.
# Double-click scripts\run_harbourcatch.bat. Docker Desktop must be running.
$ErrorActionPreference = "Continue"
$Root = Split-Path $PSScriptRoot -Parent
Set-Location $Root
if (-not (Test-Path "$Root\data\stage\landings_2024_raw.csv")) {
    Write-Host "Unzipping the source file into data\stage..." -ForegroundColor Cyan
    Expand-Archive -Force "$Root\data\landings_2024_raw.csv.zip" "$Root\data\stage"
}

Write-Host "1/4 Starting the database..." -ForegroundColor Cyan
docker compose up -d db pgadmin
do { Start-Sleep -Seconds 3; docker compose exec -T db pg_isready -U dwh -d trade | Out-Null } until ($LASTEXITCODE -eq 0)

Write-Host "2/4 Running the HarbourCatch SQL scripts (the ELT takes a few minutes)..." -ForegroundColor Cyan
New-Item -ItemType Directory -Force -Path "$Root\harbourcatch_logs" | Out-Null
foreach ($f in "hc_01_ddl", "hc_02_elt", "hc_03_rolap", "hc_04_molap", "hc_05_security") {
    Write-Host "   - $f.sql"
    docker compose exec -T db psql -U dwh -d trade -f "/sql/$f.sql" *> "$Root\harbourcatch_logs\$f.log"
}
Write-Host "   Reconciliation (expected 861877 | 861281 | 596):" -ForegroundColor Yellow
docker compose exec -T db psql -U dwh -d trade -c "SELECT (SELECT count(*) FROM hc_stg.landings_raw) AS raw_lines, (SELECT count(*) FROM hc.fact_landing) AS fact_lines, (SELECT count(*) FROM hc.reject_line) AS rejects;"

Write-Host "3/4 Starting Metabase..." -ForegroundColor Cyan
docker compose --profile bi up -d metabase
do { Start-Sleep -Seconds 5; try { $ok = (Invoke-WebRequest -UseBasicParsing http://localhost:3000/api/health -TimeoutSec 5).StatusCode -eq 200 } catch { $ok = $false } } until ($ok)

Write-Host "4/4 Done. Metabase is at http://localhost:3000" -ForegroundColor Green
Write-Host "Logs of each script: dw_lab\harbourcatch_logs\"
Read-Host "Press Enter to close"

# Copilot 開發指令

開始任何工作前，先讀並遵守根目錄 `AGENTS.md`；讀不到時不處理私有資料、不執行 live、不代填確認。

## 環境與指令

執行目錄為專案根目錄。使用 Windows、PowerShell 7.5+、Python 3.15+、uv。依賴缺少或 manifest 變更、且已允許套件網路存取時才 sync `dev.lock`；舊版 `.venv` 加 `--clear`：

```powershell
uv venv --python 3.15 .venv
uv pip sync --python .\.venv\Scripts\python.exe .\dev.lock --require-hashes --index-url https://packagefeedproxy.microsoft.io/pypi/simple/
```

離線驗證：

```powershell
pwsh -NoProfile -File .\Invoke-M365Demo.ps1 -Mode Validate -PackPath .\tests\fixtures\scenario.json -PersonaPackPath .\tests\fixtures\personas.json -NonInteractive
uv run --offline --no-sync python -m pytest -q --tb=short -p no:cacheprovider
.\.venv\Scripts\python.exe -m pytest -q tests/python/test_contract.py::test_valid_pack_and_cli --tb=short -p no:cacheprovider
pwsh -NoProfile -NonInteractive -File .\tests\powershell\Test-Unit.ps1 -Area All
pwsh -NoProfile -NonInteractive -File .\tests\powershell\Test-Unit.ps1 -Area Storage -CaseName 'bounded SharePoint redirects'
pwsh -NoProfile -NonInteractive -File .\tests\powershell\Test-Integration.ps1
```

離線測試不得連線、認證或修改 tenant。CI 不另提供 linter；已使用的檢查是 PowerShell parser 與 Python `compileall`。

## 架構

- `Invoke-M365Demo.ps1` 是入口；dot-source `engine/*.ps1` 後呼叫 `engine\Seed-Console.ps1` 的 `Invoke-SeedConsole`。
- `Seed-Console.ps1` 依 Mode 驗證、建 prepared、讀回狀態、處理全域 approval 與完成摘要；`Invoke-SeedPreflight.ps1` 先做 GET-only 預檢。
- `Seed-GraphRead.ps1` 提供共用 Graph transport 與 Python schema/fingerprint helpers；`Seed-Identity.ps1` 管身分解析，`Seed-RunState.ps1`／`Seed-Idempotency.ps1` 管 journal 與寫入核准；工作負載 adapters 分散在 `Invoke-UploadFiles.ps1`、`Invoke-SeedEmails.ps1`、`Invoke-SeedTeamsChannel.ps1` 與 `Invoke-SeedSharePoint.ps1`。
- `schemas\*.schema.json` 與 `generator\validate_pack.py` 是公開 pack／schema 權威契約；`generator\build_scenario.py` 是建置器，不是契約權威。
- `tests\python\` 為 pytest；`tests\powershell\Test-Unit.ps1` 和 `Test-Integration.ps1` 注入離線 transport，不可移除區分或改成 live fallback。

## Repository 慣例

- 不修改 `schemas\*.schema.json` 或 validator 來略過缺素材、錯誤 hash 或其他 validation failure。
- 執行結果以 `ExitCode`／`Status` 為準，不要只憑 `Seed.*` 錯誤碼判斷有沒有寫入。
- `Test-Unit.ps1` 選到零案例仍 exit 0，要看 `Passed` 數。
- 完整建立流程案例放 `Test-Integration.ps1` 或 `*.Integration.ps1`，不放 `*.Tests.ps1`。
- `*.py`、`*.json` 使用 LF；不為方便新增第二套資料契約、emails／YAML／Graph ID 格式。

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
pwsh -NoProfile -NonInteractive -File .\tests\powershell\Test-Integration.ps1 -CaseName 'existing Presenter can never'
```

建置 prepared（`--output` 須是新目錄或內容相同的既有產物，上層目錄要先存在）：

```powershell
New-Item -ItemType Directory -Force .\runs | Out-Null
uv run --no-project --python .\.venv\Scripts\python.exe python .\generator\build_scenario.py --pack .\examples\rich-training\scenario.json --personas .\personas\company-24\personas.json --output .\runs\rich-prepared
```

離線測試不得連線、認證或修改 tenant。CI 不另提供 linter；已使用的檢查是 PowerShell parser 與 Python `compileall`。CI 上 unit 約 5 分鐘、integration 約 16 分鐘，本機可能更久。

## 架構

- `Invoke-M365Demo.ps1` 是入口；依明列清單 dot-source engine 檔後呼叫 `engine\Seed-Console.ps1` 的 `Invoke-SeedConsole`。新增需 dot-source 的 engine `.ps1` 時，要加進此清單、`Test-Integration.ps1` 的清單，以及用到它的 unit 測試清單。
- `Seed-Console.ps1` 依 Mode 驗證、建 prepared、讀回狀態、處理全域 approval 與完成摘要；`Invoke-SeedPreflight.ps1` 先做 GET-only 預檢。
- 內容模式（`RunAll`／`Import`／`Preflight`／`Verify`）：app-only 驗證 → 讀 binding（`InitializePersonas` 產生；Existing 直接模式可無）並唯讀檢查身分與服務 → 在 config 所在目錄建置或比對 `runs\<runId>\prepared` → 全域 GET-only 預檢（全部 Create 或全部 Skip，混合即停止、不續跑）→ 全部 Create 時確認 `tenantId/runId` 後依序寫入 Storage → Outlook → Teams（後兩者使用 Storage 的 `AssetUrlMap`）→ 讀回驗證。`Preflight` 停在預檢；`Verify` 與全部 Skip 只讀回、不寫入 tenant。
- `Seed-GraphRead.ps1` 提供共用 Graph transport 與 Python schema/fingerprint helpers；`Seed-Identity.ps1` 管身分解析，`Seed-RunState.ps1`／`Seed-Idempotency.ps1` 管 journal 與寫入核准；工作負載 adapters 分散在 `Invoke-UploadFiles.ps1`、`Invoke-SeedEmails.ps1`、`Invoke-SeedTeamsChannel.ps1` 與 `Invoke-SeedSharePoint.ps1`。
- 內容寫入的 operation 必須由 adapter 宣告並經 `New-SeedWriteApproval` 核准；精確 request 預先列在 `Requests`，或在執行時經 adapter 驗證器比對後加入（late binding）。每個 operation 只提交一次（Teams channel 完成有狀態檢查後的有限重試）。
- engine 固定用 repo 根目錄的 `.venv\Scripts\python.exe` 做 schema 驗證與 fingerprint，PowerShell 測試也需要它；新的 worktree 要自己建 `.venv`。
- `schemas\*.schema.json` 與 `generator\validate_pack.py` 是公開 pack／schema 權威契約；`generator\build_scenario.py` 是建置器，不是契約權威。
- `tests\python\` 為 pytest；`tests\powershell\Test-Unit.ps1` 和 `Test-Integration.ps1` 注入離線 transport，不可移除區分或改成 live fallback。

## Repository 慣例

- 不修改 `schemas\*.schema.json` 或 validator 來略過缺素材、錯誤 hash 或其他 validation failure。改 `schemas\` 或 `build_scenario.py`／`validate_pack.py` 會讓舊 prepared 失效，不遷移。
- 執行結果以 `ExitCode`／`Status` 為準，不要只憑 `Seed.*` 錯誤碼判斷有沒有寫入。
- `Test-Unit.ps1` 選到零案例仍 exit 0，要看 `Passed` 數。
- 完整建立流程案例放 `Test-Integration.ps1` 或 `*.Integration.ps1`，不放 `*.Tests.ps1`。`Test-Unit.ps1` 只載入 `<Area>[.<suffix>].Tests.ps1`（`AppOnly.Tests.ps1` 由 Identity 區塊載入），其他命名會靜默略過；`Test-Integration.ps1` 只從 `Personas`／`Storage`／`Outlook`／`Teams`／`Console` 的 `.Tests.ps1` 取頂層 function 當 fixture。
- CI：PR 只跑 `unit`，只改 `*.md` 不觸發；`integration` 只在 push 到 `feat/demo-generator` 或手動觸發時跑。PR 動到 `engine` 或發布資產時，合併前執行 `gh workflow run test.yml --ref <branch>`。
- 讀 scenario 等要比對或算 fingerprint 的 JSON 用 `ConvertFrom-Json -DateKind String` 保留原始時間字串；否則帶 offset 的時間（如 `+08:00`）會轉成本機時區，可能本機（UTC+8）通過、CI（UTC）失敗。
- `*.py`、`*.json` 使用 LF；不為方便新增第二套資料契約、emails／YAML／Graph ID 格式。

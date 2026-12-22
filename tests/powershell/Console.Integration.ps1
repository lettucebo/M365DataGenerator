Test-Case 'Console prepared transformed local asset uses selected source for readiness and prepared scenario for adapters' {
    $e = New-ConsoleLifecycle -WithAssets
    $s = Read-SeedConsoleJson $e.PackPath
    $s.Remove('workbooks'); $s.assets[0].Remove('workbookId')
    $s.assets[0].localPath='source notes.txt'; $s.assets[0].mediaType='text/plain'; $s.assets[0].destination.name='notes.txt'
    $source = Join-Path $e.Directory 'source notes.txt'; [IO.File]::WriteAllText($source, 'Original source for deterministic preparation.')
    $s.assets[0].sha256 = (Get-FileHash -LiteralPath $source).Hash.ToLowerInvariant()
    $s | ConvertTo-Json -Depth 100 | Set-Content -LiteralPath $e.PackPath
    $r = Invoke-SeedConsole -Mode RunAll -ConfigPath $e.ConfigPath -PackPath $e.PackPath -NonInteractive -ConsoleHost ([SeedTestHost]::new()) -AppOptions $e.Auth -ConfirmTarget "$($e.Config.tenantId)/training01"
    Assert-ConsoleExit $r 0
    $prepared = Read-SeedConsoleJson (Join-Path $r.Summary.Reports.Prepared 'scenario.json')
    Assert-True ($prepared.assets[0].localPath -cne $s.assets[0].localPath)
}
Test-Case 'Console failure preserves actual already read-back SharePoint resource links in both summaries' {
    $e=New-ConsoleLifecycle -Workload Storage; $e.Model.Fault='Fields'
    $r=Invoke-SeedConsole -Mode RunAll -ConfigPath $e.ConfigPath -PackPath $e.PackPath -NonInteractive -ConsoleHost ([SeedTestHost]::new()) -AppOptions $e.Auth -ConfirmTarget "$($e.Config.tenantId)/training01"
    Assert-ConsoleExit $r 3
    Assert-Equal $r.Summary.ResourceLinkIndex.Count 4
    $json=Read-SeedConsoleJson $r.Summary.Reports.Json
    $md=Get-Content -LiteralPath $r.Summary.Reports.Markdown -Raw
    Assert-Equal $json.ResourceLinkIndex.Count 4
    foreach($link in $json.ResourceLinkIndex) { Assert-True ($md.Contains($link.webUrl)) }
}
Test-Case 'Console blocked Completed-run readback never reports historical receipts as newly Created' {
    $e=New-ConsoleLifecycle
    $args=@{ ConfigPath=$e.ConfigPath; PackPath=$e.PackPath; NonInteractive=$true; ConsoleHost=[SeedTestHost]::new(); AppOptions=$e.Auth }
    $r=Invoke-SeedConsole -Mode RunAll @args -ConfirmTarget "$($e.Config.tenantId)/training01"
    Assert-ConsoleExit $r 0
    $e.Model.Ledger.Clear(); $e.Model.Fault='Author'
    $r=Invoke-SeedConsole -Mode Import @args
    Assert-ConsoleExit $r 2
    Assert-Equal $r.Summary.Workloads.outlook.Created 0
    Assert-True ($r.Summary.Workloads.outlook.Blocked -gt 0)
    Assert-Equal @($e.Model.Ledger | Where-Object Method -ne GET).Count 0
}

Test-Case 'Outlook native REST object inbox responses preserve delivery verification and zero-write reruns' {
    $e = New-OutlookEnvironment
    $record = Get-SeedSessionRecord $e.Session
    $transport = $record.Transport
    $record.Transport = {
        param($Method, $Path, $Body, $RawBody)
        $value = & $transport $Method $Path $Body $RawBody
        if ($Method -ceq 'GET' -and $value -is [Collections.IDictionary]) {
            return $value | ConvertTo-Json -Depth 100 | ConvertFrom-Json
        }
        return $value
    }.GetNewClosure()
    $a = Get-OutlookTestAdapter $e
    $run = Start-OutlookTestRun $e $a
    Assert-True $run.Output.Verified
    Assert-Equal @($run.Output.Messages).Count 3
    Assert-Equal @($run.Output.Threads).Count 1
    Assert-Equal @($e.Model.Sent.Actor | Sort-Object -Unique).Count 3
    Assert-Equal @($e.Model.Ledger | Where-Object Method -ne GET).Count 3
    Assert-True (@($e.Model.Ledger | Where-Object { $_.Method -ne 'GET' -and $_.Path -like "*/$($e.Model.Presenter)/*" }).Count -eq 0)
    Assert-Equal $e.Model.Sent[0].Message.subject $e.Scenario.outlook.threads[0].messages[0].subject
    Assert-Equal $e.Model.Sent[0].Message.internetMessageHeaders[0].name 'x-m365seed-message'
    Assert-True ($e.Model.Sent[0].Message.internetMessageHeaders[0].value -match '^[0-9a-f]{64}$')
    foreach ($sent in $e.Model.Sent) {
        Assert-True ($e.Config.presenterUpn -in @(@($sent.Message.toRecipients) + @($sent.Message.ccRecipients) | ForEach-Object { $_.emailAddress.address }))
    }
    $expected = $e.Scenario.outlook.threads[0].messages[1].subject
    Assert-Equal $e.Model.Sent[1].Message.subject $expected
    Assert-Equal $e.Model.Sent[2].Message.subject $expected
    Assert-Equal @($run.Output.Messages | Where-Object { $_.mailboxes[$e.Model.Presenter].subject -CEQ $expected }).Count 2
    Assert-Equal $e.Model.Sent[1].Parent $e.Model.Sent[0].InternetMessageId
    Assert-Equal $e.Model.Sent[2].Parent $e.Model.Sent[1].InternetMessageId
    $state = Get-SeedRunState -Path $e.StatePath -RunId training01 -Context $e.Context -Operations $a.Operations -ForImport
    Assert-Equal $state.status 'Completed'
    Set-SeedOutlookRunState -Session $e.Session -Adapter $a -RunState $state
    $plan = @(Get-SeedOperationPlan -Session $e.Session -Operations $a.Operations -ResourceChecks $a.ResourceChecks -RunState $state)
    Assert-Equal @($plan | Where-Object Action -ne Skip).Count 0
    $before = @($e.Model.Ledger | Where-Object Method -ne GET).Count
    $again = Invoke-SeedEmails -Session $e.Session -Adapter $a -Plan $plan -AssetUrlMap @{}
    Assert-Equal $again.Messages $run.Output.Messages
    Assert-True (Test-SeedOutlook -Session $e.Session -Adapter $a).Verified
    Assert-Equal @($e.Model.Ledger | Where-Object Method -ne GET).Count $before
}
Test-Case 'Outlook completed receipts block false Skip on author and body' {
    $e = New-OutlookEnvironment; $a = Get-OutlookTestAdapter $e; Start-OutlookTestRun $e $a | Out-Null
    $state = Get-SeedRunState -Path $e.StatePath -RunId training01 -Context $e.Context -Operations $a.Operations
    Set-SeedOutlookRunState -Session $e.Session -Adapter $a -RunState $state
    foreach ($fault in @('Author', 'Body')) {
        $e.Model.Fault = $fault
        $plan = @(Get-SeedOperationPlan -Session $e.Session -Operations $a.Operations -ResourceChecks $a.ResourceChecks -RunState $state)
        Assert-True (@($plan | Where-Object Action -eq Block).Count -gt 0) "Missing block: $fault"
        Assert-Throws { Test-SeedOutlook -Session $e.Session -Adapter $a } 'Seed.Outlook'
    }
    $e.Model.Fault = ''
    Assert-Equal @($e.Model.Ledger | Where-Object Method -ne GET).Count 3
}
Test-Case 'Outlook delayed delivery beyond the old window completes with one POST per message' {
    $e = New-OutlookEnvironment; $a = Get-OutlookTestAdapter $e
    $e.Model.Polls.Clear(); $e.Model.Fault = 'DelayedLong'
    Assert-True (Start-OutlookTestRun $e $a).Output.Verified
    Assert-Equal $e.Model.Sent.Count 3
    Assert-Equal @($e.Model.Ledger | Where-Object Method -ne GET).Count 3
    Assert-True ($e.Model.Waits.Count -gt 12)
    Assert-Equal @($e.Model.Waits | Where-Object { $_ -ne 2 }).Count 0
}
Test-Case 'Outlook bounded delayed parent appears before submitting replies' {
    $e = New-OutlookEnvironment; $a = Get-OutlookTestAdapter $e; $e.Model.Fault = 'DelayedParent'
    Assert-True (Start-OutlookTestRun $e $a).Output.Verified
    Assert-True ($e.Model.Waits.Count -gt 0)
}
Test-Case 'Outlook branch reply uses its declared parent rather than the most recent message' {
    $e = New-OutlookEnvironment -Branch; $a = Get-OutlookTestAdapter $e
    Assert-True (Start-OutlookTestRun $e $a).Output.Verified
    Assert-Equal $e.Model.Sent[2].Parent $e.Model.Sent[0].InternetMessageId
}

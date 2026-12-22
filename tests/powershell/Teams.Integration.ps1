Test-Case 'Teams channel completion uses authoritative mode after a gateway failure without duplicating content' {
    $e = New-TeamsEnvironment
    try {
        $e.Model.Fault = 'LostThirdCompletionAck'
        $a = Get-TeamsTestAdapter $e
        Assert-True (Start-TeamsTestRun $e $a).Output.Verified
        Assert-Equal @($e.Model.Ledger | Where-Object Method -ne GET).Count ($a.Operations.Count + 2)
        Assert-Equal $e.Model.CompletedChannels.Count $e.Model.Channels.Count
    } finally { Close-SeedSession $e.Session }
}
Test-Case 'Teams service lifecycle events are not scenario messages' {
    $e = New-TeamsEnvironment
    try {
        $e.Model.Fault = 'SystemLifecycleEvents'
        $a = Get-TeamsTestAdapter $e
        Assert-True (Start-TeamsTestRun $e $a).Output.Verified
    } finally { Close-SeedSession $e.Session }
}
Test-Case 'Teams delayed complete-migration collections are GET-polled without posting any operation twice' {
    $e = New-TeamsEnvironment
    try {
        $e.Model.Fault = 'DelayedCollections'
        $a = Get-TeamsTestAdapter $e
        $result = Start-TeamsTestRun $e $a
        Assert-True $result.Output.Verified
        Assert-Equal @($e.Model.Ledger | Where-Object Method -ne GET).Count $a.Operations.Count
        Assert-True (@($e.Model.CollectionPolls.Values | Where-Object { $_ -ge 9 }).Count -gt 0)
        Assert-Equal $e.Model.CompletedChannels.Count 2
        Assert-Equal $result.Output.Messages.Count 4
        $posts = @($e.Model.Ledger | Where-Object { $_.Method -eq 'POST' -and $_.Path -match '/messages(?:/[^/]+/replies)?$' })
        Assert-Equal $posts[0].Body.from.user.id $e.Model.Ids.alice
        Assert-Equal $posts[1].Body.from.user.id $e.Model.Ids.bob
        Assert-True ($posts[1].Path.EndsWith('/' + $result.Output.Messages[0].id + '/replies'))
    } finally { Close-SeedSession $e.Session }
}
Test-Case 'Teams completed readback blocks wrong author and content' {
    $e = New-TeamsEnvironment
    try {
        $a = Get-TeamsTestAdapter $e; $null = Start-TeamsTestRun $e $a
        $before = @($e.Model.Ledger | Where-Object Method -ne GET).Count
        foreach ($fault in @('Actor', 'Content')) {
            $e.Model.Fault = $fault
            Assert-Throws { Test-SeedTeams -Session $e.Session -Adapter $a } 'Seed.Teams.Verify' | Out-Null
        }
        Assert-Equal @($e.Model.Ledger | Where-Object Method -ne GET).Count $before
    } finally { Close-SeedSession $e.Session }
}
Test-Case 'Teams lost accepted root write retains Unknown and never partial repair' {
    $e = New-TeamsEnvironment
    try {
        $a = Get-TeamsTestAdapter $e; $e.Model.Fault = 'LostRoot'
        Assert-Throws { Start-TeamsTestRun $e $a } 'Seed.Teams.Stopped' | Out-Null
        $state = Get-Content $e.StatePath -Raw | ConvertFrom-Json -AsHashtable
        Assert-Equal $state.status 'Blocked'
        Assert-Equal @($state.results | Where-Object status -eq Unknown).Count 1
        Assert-Equal $e.Model.Messages.Count 1
        Assert-Equal @($e.Model.Ledger | Where-Object { $_.Method -ceq 'POST' -and $_.Path.EndsWith('/messages') }).Count 1
        Assert-True (-not $e.Model.CompletedTeam)
        $before = @($e.Model.Ledger | Where-Object Method -ne GET).Count
        Assert-Throws { Get-SeedRunState -Path $e.StatePath -RunId training01 -Context $e.Context -Operations $a.Operations -ForImport } 'Seed.State.Blocked' | Out-Null
        Assert-Equal @($e.Model.Ledger | Where-Object Method -ne GET).Count $before
    } finally { Close-SeedSession $e.Session }
}

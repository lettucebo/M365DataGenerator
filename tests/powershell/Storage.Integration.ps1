Test-Case 'Storage provisioning polls Group site default drive List and root readiness then reruns with zero writes' {
    $e = New-StorageEnvironment
    foreach ($stage in @('GroupSite', 'DefaultDrive', 'DefaultList', 'DefaultRoot', 'LibraryList', 'LibraryDrive', 'LibraryRoot', 'ListRead')) {
        $e.Model.PendingReads[$stage] = @{ Remaining = $(if ($stage -cin @('GroupSite', 'LibraryDrive', 'ListRead')) { 2 } else { 1 }); Status = 404; Attempts = 0 }
    }
    $a = Get-StorageTestAdapter $e
    $result = Start-StorageTestRun $e $a
    Assert-True $result.Verified
    Assert-Equal @($e.Model.Delays.ToArray()) @(5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5)
    foreach ($pending in $e.Model.PendingReads.Values) { Assert-Equal $pending.Remaining 0 }
    Assert-Equal @($e.Model.Ledger | Where-Object { $_.Method -ceq 'POST' -and $_.Path -ceq '/groups' }).Count 1
    Assert-Equal @($e.Model.Ledger | Where-Object { $_.Method -ceq 'POST' -and $_.Path -match '^/sites/[^/]+/lists$' }).Count 2
    Assert-Equal $result.AssetUrlMap.Count 2
    Assert-Equal @($result.ResourceLinkIndex).Count 4
    Assert-Equal @($result.ResourceLinkIndex.kind | Sort-Object) @('documentLibrary', 'documentLibrary', 'list', 'site')
    foreach ($asset in $result.AssetUrlMap.Values) { Assert-True $asset.presenterVerified; Assert-True ($asset.webUrl -match '^https://'); Assert-True ($asset.sourceSha256 -match '^[a-f0-9]{64}$') }
    Assert-True (($result | ConvertTo-Json -Depth 50) -notmatch 'sig=|uploadUrl|downloadUrl')
    Assert-Equal $result.PresenterProof.Kind GraphStructural
    Assert-Equal $result.PresenterProof.ActualUiStatus Required
    Assert-Equal $result.PresenterProof.RemoteAclStatus NotProven
    foreach ($link in $result.ResourceLinkIndex) { Assert-Equal $link.presenterAccessStatus StructuralVerified }
    Assert-True (($result | ConvertTo-Json -Depth 50) -notmatch 'ActualUiStatus":"Passed')
    $hash = (Get-FileHash $e.StatePath).Hash
    $fresh = Get-StorageTestAdapter $e
    $state = Get-SeedRunState -Path $e.StatePath -RunId training01 -Context $e.Context -Operations $fresh.Operations -ForImport
    Assert-Equal $state.status Completed
    Set-SeedStorageRunState -Session $e.Session -Adapter $fresh -RunState $state
    $before = @($e.Model.Ledger | Where-Object Method -ne GET).Count
    $plan = @(Get-SeedOperationPlan -Session $e.Session -Operations $fresh.Operations -ResourceChecks $fresh.ResourceChecks -RunState $state)
    Assert-Equal @($plan | Where-Object Action -ne Skip).Count 0
    $again = Invoke-UploadFiles -Session $e.Session -Adapter $fresh -Plan $plan
    Assert-True $again.Verified
    Assert-Equal $again.AssetUrlMap $result.AssetUrlMap
    Assert-Equal $again.PresenterProof $result.PresenterProof
    Assert-Equal @($again.ResourceLinkIndex).Count 4
    foreach ($link in $again.ResourceLinkIndex) { Assert-Equal $link.presenterAccessStatus StructuralVerified }
    Assert-Equal @($e.Model.Ledger | Where-Object Method -ne GET).Count $before
    Assert-Equal $e.Model.Delays.Count 11
    Assert-Equal (Get-FileHash $e.StatePath).Hash $hash
}
Test-Case 'Storage accepts SharePoint DOCX Property Promotion with unchanged document XML through Verify' {
    $e = New-StorageEnvironment -SharePointDocx; $e.Model.Fault = 'PropertyPromotion'; $a = Get-StorageTestAdapter $e
    $result = Start-StorageTestRun $e $a
    Assert-True $result.Verified
    $operation = @($a.Operations | Where-Object { $_.Workload -ceq 'sharepoint' -and $_.StorageScope.Kind -ceq 'Content' -and $_.StorageScope.Name -ceq 'Shared.docx' })[0]
    $storage = Get-SeedStorageRecord $e.Session $a
    $file = @($e.Model.Items.Values | Where-Object { $_.ContainsKey('Bytes') -and $_.name -ceq 'Shared.docx' })[0]
    $sourceDocument = Get-StorageZipEntryBytes ([IO.File]::ReadAllBytes($storage.Assets.shared.Path)) 'word/document.xml'
    $remoteDocument = Get-StorageZipEntryBytes ([byte[]]$file.Bytes) 'word/document.xml'
    $null = Get-StorageZipEntryBytes ([byte[]]$file.Bytes) 'customXml/item1.xml'
    $null = Get-StorageZipEntryBytes ([byte[]]$file.Bytes) '[trash]/0000.dat'
    Assert-Equal ([Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($sourceDocument))) ([Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($remoteDocument)))
    Assert-True ([long]$file.size -ne $operation.StorageScope.Size)
    Assert-True ($file.file.hashes.sha256Hash -cne $operation.StorageScope.Sha256)
    $snapshot = $storage.Evidence[$operation.OperationId]
    Assert-Equal $snapshot.sha256 $operation.StorageScope.Sha256
    Assert-Equal $snapshot.remoteSha256 $file.file.hashes.sha256Hash
    Assert-Equal $snapshot.size $file.size
    Assert-True (Test-SeedStorage -Session $e.Session -Adapter $a).Verified
}
Test-Case 'Storage SharePoint XLSX Property Promotion rejects changed shared strings and accepts custom XML relationships' {
    $e = New-StorageEnvironment -SharePointXlsx; $e.Model.Fault = 'PropertyPromotionContent'; $a = Get-StorageTestAdapter $e
    $failure = $null
    try { Start-StorageTestRun $e $a | Out-Null } catch { $failure = $_.Exception }
    Assert-True ($null -ne $failure)
    Assert-Equal $failure.Data['SeedDiagnostic'].ErrorCode 'Seed.Storage.Content'

    $e = New-StorageEnvironment -SharePointXlsx; $e.Model.Fault = 'PropertyPromotionCustomXmlRelationship'; $a = Get-StorageTestAdapter $e
    Assert-True (Start-StorageTestRun $e $a).Verified
}
Test-Case 'Storage complete receipts never Skip changed content or ACL' {
    $e = New-StorageEnvironment; $a = Get-StorageTestAdapter $e
    Start-StorageTestRun $e $a | Out-Null
    $state = Get-SeedRunState -Path $e.StatePath -RunId training01 -Context $e.Context -Operations $a.Operations
    Set-SeedStorageRunState -Session $e.Session -Adapter $a -RunState $state
    $before = @($e.Model.Ledger | Where-Object Method -ne GET).Count
    foreach ($fault in @('Content', 'ACL')) {
        $e.Model.Fault = $fault
        $p = @(Get-SeedOperationPlan -Session $e.Session -Operations $a.Operations -ResourceChecks $a.ResourceChecks -RunState $state)
        Assert-True (@($p | Where-Object Action -eq Block).Count -gt 0) "Missing block: $fault"
        Assert-Throws { Test-SeedStorage -Session $e.Session -Adapter $a } 'Seed.Storage' | Out-Null
    }
    Assert-Equal @($e.Model.Ledger | Where-Object Method -ne GET).Count $before
}
Test-Case 'Storage uncertain group create and upload preserve Unknown with no retry or repair' {
    foreach ($fault in @('UnknownGroup', 'UnknownUpload')) {
        $e = New-StorageEnvironment; $a = Get-StorageTestAdapter $e; $e.Model.Fault = $fault
        Assert-Throws { Start-StorageTestRun $e $a } 'Seed.Graph|Seed.Storage' | Out-Null
        $state = Get-SeedRunState -Path $e.StatePath -RunId training01 -Context $e.Context -Operations $a.Operations
        Assert-Equal $state.status Blocked
        Assert-Equal @($state.results | Where-Object status -eq Unknown).Count 1
        Assert-Equal $e.Model.Delays.Count 0
        if ($fault -eq 'UnknownGroup') {
            Assert-Equal $e.Model.Groups.Count 1
            Assert-Equal @($e.Model.Ledger | Where-Object { $_.Method -ceq 'POST' -and $_.Path -ceq '/groups' }).Count 1
        }
        if ($fault -eq 'UnknownUpload') { Assert-Equal @($e.Model.Ledger | Where-Object Method -ceq PUT).Count 1 }
        $before = @($e.Model.Ledger | Where-Object Method -ne GET).Count
        Assert-Throws { Get-SeedRunState -Path $e.StatePath -RunId training01 -Context $e.Context -Operations $a.Operations -ForImport } 'Seed.State.Blocked' | Out-Null
        Assert-Equal @($e.Model.Ledger | Where-Object Method -ne GET).Count $before
    }
}
Test-Case 'Storage actual webUrl fallback and authoritative bytes are exercised' {
    $e = New-StorageEnvironment; $e.Model.Fault = 'InitialLinks'; $a = Get-StorageTestAdapter $e
    $result = Start-StorageTestRun $e $a
    Assert-Equal $result.ResourceLinkIndex.Count 4
    Assert-Equal $result.AssetUrlMap.Count 2
    $e.Model.Fault = 'Bytes'
    $ledgerStart = $e.Model.Ledger.Count
    $verified = Test-SeedStorage -Session $e.Session -Adapter $a
    Assert-True $verified.Verified
    $contentReads = @($e.Model.Ledger | Select-Object -Skip $ledgerStart | Where-Object { $_.Method -ceq 'GET' -and $_.Path -match '^/drives/[^/]+/items/[^/]+/content$' } | ForEach-Object { $_.Path } | Sort-Object -Unique)
    $expectedReads = @($result.AssetUrlMap.Values | ForEach-Object {
        $file = $e.Model.Items[$_.resourceId]
        "/drives/$($file.parentReference.driveId)/items/$($file.id)/content"
    } | Sort-Object -Unique)
    Assert-Equal $contentReads $expectedReads
}
Test-Case 'Storage native REST JSON objects from both transports keep folder ids payloads ACL fields and the zero-write rerun' {
    $e = New-StorageEnvironment; $e.Model.Fault = 'PagedMembers'
    $native = Use-StorageNativeJsonTransports $e
    $a = Get-StorageTestAdapter $e
    $result = Start-StorageTestRun $e $a
    Assert-True $result.Verified
    Assert-True ($native.GraphPost -gt 0 -and $native.Graph -gt $native.GraphPost -and $native.UploadPut -gt 0) 'Both transports must have returned native objects.'
    Assert-Equal $native.UploadPut @($e.Model.Ledger | Where-Object Method -ceq PUT).Count
    $state = Get-SeedRunState -Path $e.StatePath -RunId training01 -Context $e.Context -Operations $a.Operations -ForImport
    Assert-Equal $state.status Completed
    $storage = Get-SeedStorageRecord $e.Session $a
    $folders = @($a.Operations | Where-Object { $_.StorageScope.Kind -ceq 'Folder' })
    $posts = @($e.Model.Ledger | Where-Object { $_.Method -ceq 'POST' -and $_.Path -match '^/drives/[^/]+/items/[^/]+/children$' })
    Assert-True ($folders.Count -gt 0)
    Assert-Equal $posts.Count $folders.Count
    foreach ($folder in $folders) {
        $created = @($state.results | Where-Object { $_.id -ceq $folder.OperationId -and $_.status -ceq 'Verified' })
        Assert-Equal $created.Count 1
        $item = $e.Model.Items[$created[0].objectId]
        Assert-True ($item.name -ceq $folder.StorageScope.Name -and $item.ContainsKey('folder')) 'The journal must hold the folder ID returned by the POST.'
        $sent = @($posts | Where-Object { $_.Body.name -ceq $folder.StorageScope.Name })
        Assert-True ($sent.Count -ge 1 -and $sent[0].Body.Contains('folder') -and $sent[0].Body['@microsoft.graph.conflictBehavior'] -ceq 'fail') 'The approved folder payload must be what was sent.'
        $access = $storage.Evidence[$folder.OperationId].access
        Assert-Equal $access.presenterId $e.Model.Presenter
        if ($folder.Workload -ceq 'onedrive') { Assert-True $access.read }
        else {
            Assert-Equal $access.kind GraphStructural
            Assert-Equal $access.remoteAclStatus NotProven
            Assert-Equal $access.groupId 'dddddddd-dddd-4ddd-8ddd-dddddddddddd'
            Assert-Equal $access.inheritance.model ToolCreatedGroupInheritanceV1
            Assert-Equal @($access.sharingPermissions).Count 0
        }
    }
    $list = @($a.Operations | Where-Object { $_.StorageScope.Kind -ceq 'List' })[0]
    $listId = $storage.Ids[$list.OperationId]
    $e.Model.Lists[$listId].columns += @(
        @{ id = [guid]::NewGuid().ToString(); name = '_ColorTag'; displayName = 'Color Tag'; readOnly = $true; text = @{ allowMultipleLines = $false } },
        @{ id = [guid]::NewGuid().ToString(); name = '_IsRecord'; displayName = 'Item is a Record'; readOnly = $true }
    )
    $snapshot = Get-SeedStorageSnapshot $e.Session $storage $list
    Assert-Equal $snapshot.columns.Count $list.StorageScope.Body.columns.Count
    $writes = @($e.Model.Ledger | Where-Object Method -ne GET).Count; $reads = $native.Graph
    Set-SeedStorageRunState -Session $e.Session -Adapter $a -RunState $state
    $plan = @(Get-SeedOperationPlan -Session $e.Session -Operations $a.Operations -ResourceChecks $a.ResourceChecks -RunState $state)
    Assert-Equal @($plan | Where-Object Action -ne Skip).Count 0
    $again = Invoke-UploadFiles -Session $e.Session -Adapter $a -Plan $plan
    Assert-True $again.Verified
    foreach ($key in $result.AssetUrlMap.Keys) { Assert-Equal $again.AssetUrlMap[$key].resourceId $result.AssetUrlMap[$key].resourceId }
    Assert-True ($native.Graph -gt $reads) 'The rerun must read back through the native transport.'
    Assert-Equal @($e.Model.Ledger | Where-Object Method -ne GET).Count $writes
}
Test-Case 'Storage provisioned sharing identities remain stable through complete Simple creation and zero-write rerun' {
    $e = New-StorageEnvironment
    try {
        $e.Model.Fault = 'PermissionMetadata'
        $a = Get-SeedStorageAdapter -Session $e.Session -Scenario $e.Scenario -PreparedPath $e.PreparedPath -Context $e.Context -RunId training01 -StatePath $e.StatePath
        Assert-Equal @($a.Operations | Where-Object { $_.Workload -ceq 'sharepoint' -and $_.StorageScope.SharingEvidenceVersion -ne 2 }).Count 0
        $result = Start-StorageTestRun $e $a
        Assert-Equal $result.AssetUrlMap.Count 2
        $state = Get-SeedRunState -Path $e.StatePath -RunId training01 -Context $e.Context -Operations $a.Operations -ForImport
        Set-SeedStorageRunState $e.Session $a $state
        $before = @($e.Model.Ledger | Where-Object Method -ne GET).Count
        $plan = @(Get-SeedOperationPlan -Session $e.Session -Operations $a.Operations -ResourceChecks $a.ResourceChecks -RunState $state)
        Assert-Equal @($plan | Where-Object Action -ne Skip).Count 0
        Invoke-UploadFiles -Session $e.Session -Adapter $a -Plan $plan | Out-Null
        Assert-Equal @($e.Model.Ledger | Where-Object Method -ne GET).Count $before
    } finally { Close-SeedSession $e.Session }
}
Test-Case 'Storage existingAccess links preserve private group proof without storing links' {
    $e = New-StorageEnvironment
    $e.Model.Fault = 'ExistingAccess'
    $a = Get-StorageTestAdapter $e
    $result = Start-StorageTestRun $e $a
    $storage = Get-SeedStorageRecord $e.Session $a
    Assert-True (($storage.Evidence | ConvertTo-Json -Depth 100) -notmatch 'never-store-this|private\?sig=')
    Assert-True (($storage.Evidence | ConvertTo-Json -Depth 100) -match 'existingAccess')
}
Test-Case 'Storage simple upload defaults to fail-only Graph byte PUT and a completed zero-write rerun' {
    $e = New-StorageEnvironment
    $a = Get-SeedStorageAdapter -Session $e.Session -Scenario $e.Scenario -PreparedPath $e.PreparedPath -Context $e.Context -RunId training01 -StatePath $e.StatePath
    Assert-Equal @($a.Operations | Where-Object { $_.StorageScope.Kind -ceq 'Session' }).Count 0
    $result = Start-StorageTestRun $e $a
    Assert-Equal $result.AssetUrlMap.Count 2
    $puts = @($e.Model.Ledger | Where-Object Method -ceq PUT)
    Assert-Equal $puts.Count 2
    Assert-Equal @($puts | Where-Object { -not $_.Path.EndsWith('?@microsoft.graph.conflictBehavior=fail', [StringComparison]::Ordinal) }).Count 0
    Assert-Equal $e.Model.Uploads.Count 0
    $state = Get-SeedRunState -Path $e.StatePath -RunId training01 -Context $e.Context -Operations $a.Operations -ForImport
    Set-SeedStorageRunState -Session $e.Session -Adapter $a -RunState $state
    $before = @($e.Model.Ledger | Where-Object Method -ne GET).Count
    $plan = @(Get-SeedOperationPlan -Session $e.Session -Operations $a.Operations -ResourceChecks $a.ResourceChecks -RunState $state)
    Assert-Equal @($plan | Where-Object Action -ne Skip).Count 0
    Invoke-UploadFiles -Session $e.Session -Adapter $a -Plan $plan | Out-Null
    Assert-Equal @($e.Model.Ledger | Where-Object Method -ne GET).Count $before
}

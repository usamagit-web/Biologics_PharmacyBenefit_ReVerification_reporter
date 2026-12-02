$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
$workspaceRoot = Split-Path -Parent $projectRoot
$script:assertions = 0
$checks = [Collections.Generic.List[string]]::new()
function Assert-Fact([bool]$condition, [string]$message) {
    if (-not $condition) { throw $message }
    $script:assertions++
}
function Read-Workflow([string]$relative) {
    return [xml][IO.File]::ReadAllText((Join-Path $projectRoot $relative))
}

$init = Read-Workflow 'Framework/InitAllSettings.xaml'
$download = $init.SelectSingleNode("//*[local-name()='DownloadStorageFile']")
Assert-Fact ($null -ne $download) 'Initialization must download configuration.'
foreach ($relative in @(
    'Biologics_PharmacyBenefit_ReVerification_Dispatcher/Framework/InitAllSettings.xaml',
    'Biologics_PharmacyBenefit_ReVerification_Performer/Biologics_PharmacyBenefit_ReVerification_Performer/Framework/InitAllSettings.xaml'
)) {
    $producer = [xml][IO.File]::ReadAllText((Join-Path $workspaceRoot $relative))
    $bucket = $producer.DocumentElement.Attributes | Where-Object LocalName -eq 'InitAllSettings.in_StorageBucketName'
    $folder = $producer.DocumentElement.Attributes | Where-Object LocalName -eq 'InitAllSettings.in_OrchestratorFolder'
    Assert-Fact ($download.GetAttribute('StorageBucketName') -ceq $bucket.Value) 'Bucket differs from actual producer.'
    Assert-Fact ($download.GetAttribute('FolderPath') -ceq $folder.Value) 'Folder differs from actual producer.'
}
Assert-Fact ($download.GetAttribute('Path') -ceq 'ReporterConfig.json') 'Wrong bucket object key.'
$checks.Add('Bootstrap matches both producers')

Assert-Fact ($init.SelectNodes("//*[local-name()='ReadTextFile']").Count -eq 0) 'Initialization must have no local config fallback.'
$initInvokes = $init.SelectNodes("//*[local-name()='InvokeWorkflowFile']")
Assert-Fact ($initInvokes.Count -eq 1 -and $initInvokes[0].GetAttribute('WorkflowFileName') -ceq 'Reporting/LoadReporterConfig.xaml') 'Download must feed the shared loader.'
Assert-Fact ($init.OuterXml.Contains('Guid.NewGuid()')) 'Each config download needs a fresh isolated directory.'
Assert-Fact (-not $init.OuterXml.Contains('[False]')) 'No disabled fallback or dead parser blocks.'
$checks.Add('Fresh download without local fallback')

$config = Get-Content -LiteralPath (Join-Path $projectRoot 'ReporterConfig.json') -Raw | ConvertFrom-Json
Assert-Fact ($config.Settings.ConfigScope -ceq 'Reporter') 'Reporter scope missing.'
foreach ($eventName in @('Success','Failure')) {
    Assert-Fact ($config.Settings."Email${eventName}Enabled" -is [bool]) 'Email toggles must be JSON booleans.'
    Assert-Fact (-not [string]::IsNullOrWhiteSpace($config.Settings."Email${eventName}Recipients")) 'Event recipients missing.'
    Assert-Fact ($config.Settings."Email${eventName}Html" -match '(?is)<html\b.*</html>') 'Full event HTML missing.'
    Assert-Fact (-not [string]::IsNullOrWhiteSpace($config.Settings."Email${eventName}Subject")) 'Event subject missing.'
}
Assert-Fact ($config.Constants.MaxRetryNumber -eq 0 -and $config.Constants.MaxConsecutiveSystemExceptions -eq 1 -and $config.Constants.ShouldMarkJobAsFaulted) 'Reporter must fail once without retry.'
$checks.Add('Complete central config and failure policy')

$mail = (Read-Workflow 'Reporting/SendReporterOutlook.xaml').SelectSingleNode("//*[local-name()='SendMailConnections']")
Assert-Fact ($mail.GetAttribute('InputType') -ceq 'HTML') 'Outlook body must be HTML.'
Assert-Fact ($mail.GetAttribute('SaveAsDraft') -ceq 'True' -and $mail.GetAttribute('Result') -ceq '[strMessageId]') 'Create one draft to attach the shared inline logo before sending.'
$senderTree = Read-Workflow 'Reporting/SendReporterOutlook.xaml'
$draftSend = $senderTree.SelectSingleNode("//*[local-name()='SendDraftEmailConnections']")
$logoAttach = $senderTree.SelectSingleNode("//*[local-name()='HttpRequestConnections']")
Assert-Fact ($draftSend.GetAttribute('MessageId') -ceq '[strMessageId]') 'Submit the exact prepared draft once.'
Assert-Fact ($logoAttach.GetAttribute('Body') -ceq '[DirectCast(in_Config("EmailLogoAttachmentJson"),String)]') 'Attach the central shared logo.'
Assert-Fact ($config.Settings.EmailSuccessHtml.Contains('cid:biologics-brand-logo') -and $config.Settings.EmailFailureHtml.Contains('cid:biologics-brand-logo')) 'Both templates must use the inline logo.'
Assert-Fact ($mail.GetAttribute('AttachmentInputMode') -ceq 'FilePaths' -and $mail.GetAttribute('AttachmentPaths') -ceq '[in_Attachments]') 'Outlook must use the renderer attachment policy.'
Assert-Fact ($mail.GetAttribute('ConnectionId') -ceq $config.Settings.OutlookConnectionId) 'Outlook binding and config mismatch.'
$checks.Add('Direct Outlook uses configured HTML and attachments')

$writer = (Read-Workflow 'Reporting/WriteExcelReport.xaml').OuterXml
Assert-Fact ($writer.IndexOf('_VerifiedReportPath') -gt $writer.IndexOf('<ui:MoveFile')) 'Verification provenance must follow final workbook promotion.'
$checks.Add('Attachment provenance follows workbook promotion')

$main = Read-Workflow 'Main.xaml'
$reset = $main.SelectSingleNode("//*[local-name()='Assign' and @DisplayName='Assign SystemException (initialization)']")
Assert-Fact ($reset.InnerText.Contains('If(ConsecutiveSystemExceptions > 0,SystemException,Nothing)')) 'Reinitialization must preserve terminal processing exception.'
$originalThrow = $main.SelectSingleNode("//*[local-name()='Throw' and @DisplayName='Propagate original terminal processing exception']")
Assert-Fact ($originalThrow.GetAttribute('Exception').StartsWith('[If(SystemException,')) 'Failure limit must propagate original exception instance.'
Assert-Fact ($main.SelectSingleNode("//*[local-name()='TerminateWorkflow']").GetAttribute('Exception') -ceq '[SystemException]') 'Final fault must retain processing exception.'
$checks.Add('Framework preserves original terminal exception')

$notification = Read-Workflow 'Reporting/SendReporterNotification.xaml'
$emailCatch = $notification.SelectSingleNode("//*[local-name()='Catch']")
Assert-Fact ($null -ne $emailCatch) 'Email delivery must have its own catch.'
Assert-Fact ($emailCatch.SelectNodes(".//*[local-name()='Throw' or local-name()='Rethrow']").Count -eq 0) 'Email error must not replace processing error.'
Assert-Fact ($emailCatch.OuterXml.Contains('_EmailException') -and -not $emailCatch.OuterXml.Contains('[in_Exception]')) 'Delivery exception must be retained separately.'
$checks.Add('Email failure containment')

$manifest = Get-Content -LiteralPath (Join-Path $projectRoot 'project.json') -Raw | ConvertFrom-Json
function Test-OfflineWorkflow([string]$relative, [string]$deliveryOverride, [Collections.Generic.HashSet[string]]$seen, [string]$reportingOverride = '') {
    $relative = $relative.Replace('\','/')
    if (-not $seen.Add($relative + '|' + $deliveryOverride + '|' + $reportingOverride)) { return }
    Assert-Fact ($relative -notin @('Main.xaml','Reporting/SendReporterOutlook.xaml','Reporting/Daily/ReportingTransport.xaml')) 'Offline suite reaches a live entry point.'
    $workflowTree = Read-Workflow $relative
    foreach ($node in $workflowTree.SelectNodes('//*')) {
        Assert-Fact ($node.LocalName -notin @('DownloadStorageFile','ReadStorageText','WriteStorageText','ListStorageFiles','SendMailConnections','SendDraftEmailConnections','HttpRequestConnections','OrchestratorHttpRequest','GetQueueItem','GetTransactionItem','AddQueueItem','SetTransactionStatus','UploadStorageFile')) "Offline suite reaches live activity: $relative / $($node.LocalName)"
        if ($node.LocalName -ne 'InvokeWorkflowFile') { continue }
        $childPath = $node.GetAttribute('WorkflowFileName').Replace('\','/')
        if ($childPath -ceq '[in_DeliveryWorkflow]') {
            Assert-Fact ($deliveryOverride -ceq 'Tests/FakeReporterDelivery.xaml') 'Unresolved email transport in offline graph.'
            $childPath = $deliveryOverride
        } elseif ($childPath -ceq '[in_TransportWorkflow]') {
            Assert-Fact ($reportingOverride -ceq 'Tests/FakeReportingTransport.xaml') 'Unresolved reporting transport in offline graph.'
            $childPath = $reportingOverride
        } else { Assert-Fact (-not $childPath.StartsWith('[')) 'Unrecognized dynamic workflow in offline graph.' }
        $childDelivery = ''
        $childReporting = ''
        foreach ($parameter in $node.SelectNodes("./*[local-name()='InvokeWorkflowFile.Arguments']/*")) {
            $key = $parameter.GetAttribute('Key','http://schemas.microsoft.com/winfx/2006/xaml')
            if ($key -ceq 'in_DeliveryWorkflow') {
                Assert-Fact ($parameter.InnerText.Trim() -ceq 'Tests/FakeReporterDelivery.xaml') 'Offline email override must be explicit fake delivery.'
                $childDelivery = 'Tests/FakeReporterDelivery.xaml'
            }
            if ($key -ceq 'in_TransportWorkflow') {
                $value = $parameter.InnerText.Trim()
                Assert-Fact ($value -ceq 'Tests/FakeReportingTransport.xaml' -or ($value -ceq '[in_TransportWorkflow]' -and $reportingOverride -ceq 'Tests/FakeReportingTransport.xaml')) 'Offline reporting override must resolve to the fake adapter.'
                $childReporting = 'Tests/FakeReportingTransport.xaml'
            }
        }
        Test-OfflineWorkflow $childPath $childDelivery $seen $childReporting
    }
}
Assert-Fact ($manifest.designOptions.fileInfoCollection.Count -eq 3) 'Expected three registered offline suites.'
foreach ($case in $manifest.designOptions.fileInfoCollection) {
    Test-OfflineWorkflow $case.fileName '' ([Collections.Generic.HashSet[string]]::new())
}
foreach ($ordinarySuite in @('Tests/ReporterEventContractTests.xaml','Tests/ReporterDailyIntegrationTests.xaml','Tests/ReporterStoredHistoryTests.xaml')) {
    Test-OfflineWorkflow $ordinarySuite '' ([Collections.Generic.HashSet[string]]::new())
}
$checks.Add('All six offline suites have no reachable live actions')

$sources = @((Join-Path $projectRoot 'Main.xaml')) + @(Get-ChildItem (Join-Path $projectRoot 'Framework') -Filter '*.xaml' | ForEach-Object FullName) + @(Get-ChildItem (Join-Path $projectRoot 'Reporting') -Filter '*.xaml' -Recurse | ForEach-Object FullName)
$prohibited = @('AddQueueItem','BulkAddQueueItems','SetQueueItemStatus','InvokeCode','InvokeMethod','InvokePowerShell','InvokeProcess')
$transportPath = Join-Path $projectRoot 'Reporting/Daily/ReportingTransport.xaml'
foreach ($source in $sources) {
    $workflowTree = [xml][IO.File]::ReadAllText($source)
    foreach ($node in $workflowTree.SelectNodes('//*')) {
        Assert-Fact ($node.LocalName -notin $prohibited) "Prohibited production activity: $source / $($node.LocalName)"
        if ($node.LocalName -in @('GetQueueItem','GetTransactionItem','SetTransactionStatus','UploadStorageFile','WriteStorageText','ReadStorageText','ListStorageFiles')) {
            Assert-Fact ([IO.Path]::GetFullPath($source) -eq [IO.Path]::GetFullPath($transportPath)) 'Reporting mutations must be isolated in the transport adapter.'
        }
        if ($node.LocalName -eq 'GetQueueItem') {
            Assert-Fact ($node.GetAttribute('QueueType') -ceq '[DirectCast(in_Config("ReportingQueueName"),String)]') 'Queue consumption must use only the reporting queue setting.'
        }
    }
}
$process = Read-Workflow 'Framework/Process.xaml'
Assert-Fact ($process.SelectNodes("//*[local-name()='InvokeWorkflowFile']").Count -eq 1 -and $process.OuterXml.Contains('Reporting/Daily/RunDailyReporting.xaml')) 'Process must use one daily reporting route.'
$checks.Add('Reporting mutations isolated; Main uses one daily route; no runtime scripts')
$sources += @(Get-ChildItem $PSScriptRoot -Filter '*.xaml' | ForEach-Object FullName)
foreach ($source in $sources) {
    $workflowTree = [xml][IO.File]::ReadAllText($source)
    $ids = @($workflowTree.SelectNodes('//@*') | Where-Object LocalName -eq 'IdRef' | ForEach-Object Value)
    Assert-Fact ($ids.Count -eq @($ids | Sort-Object -Unique).Count) "Duplicate activity IdRefs: $source"
}
$checks.Add('Unique workflow activity IDs')

$result = [ordered]@{ Result='Passed'; Checks=$checks.Count; Assertions=$script:assertions; Details=@($checks); MainExecuted=$false; RealEmailsSent=0; RemoteMutations=0 }
$evidenceDirectory = Join-Path $projectRoot 'Data/Output/SyntheticTests/Email'
New-Item -ItemType Directory -Path $evidenceDirectory -Force | Out-Null
$json = $result | ConvertTo-Json -Depth 10
[IO.File]::WriteAllText((Join-Path $evidenceDirectory 'source-contract-results.json'),$json)
Write-Output $json



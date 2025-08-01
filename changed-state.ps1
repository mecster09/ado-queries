# ================================
# Configuration Section
# ================================
$organization = "your-org"            # e.g., "mycompany"
$project = "your-project"             # e.g., "MyProject"
$pat = "your-pat-token"               # Store securely in production
$workItemIds = @()                    # e.g., @(123, 456) or leave empty to include all
$fromState = "New"
$toState = "Active"
$daysBack = 7
$outputCsvPath = "WorkItemStateChanges.csv"

# ================================
# Setup
# ================================
$base64AuthInfo = [Convert]::ToBase64String([Text.Encoding]::ASCII.GetBytes(":$pat"))
$headers = @{
    Authorization = "Basic $base64AuthInfo"
    "Content-Type" = "application/json"
}

$startDate = (Get-Date).AddDays(-$daysBack).ToString("yyyy-MM-ddTHH:mm:ssZ")
$results = @()

# ================================
# Step 1: Query for recently changed work items
# ================================
$wiql = @{
    query = @"
SELECT [System.Id]
FROM WorkItems
WHERE [System.TeamProject] = '$project'
AND [System.ChangedDate] >= '$startDate'
"@
}

if ($workItemIds.Count -gt 0) {
    $idFilter = $workItemIds -join ","
    $wiql.query += " AND [System.Id] IN ($idFilter)"
}

$wiqlBody = $wiql | ConvertTo-Json -Depth 3
$wiqlUrl = "https://dev.azure.com/$organization/$project/_apis/wit/wiql?api-version=7.1-preview.2"
$response = Invoke-RestMethod -Uri $wiqlUrl -Method Post -Headers $headers -Body $wiqlBody
$workItemIdsToCheck = $response.workItems | ForEach-Object { $_.id }

if ($workItemIdsToCheck.Count -eq 0) {
    Write-Output "No work items found."
    return
}

# ================================
# Step 2: Process change history
# ================================
foreach ($id in $workItemIdsToCheck) {
    $revUrl = "https://dev.azure.com/$organization/$project/_apis/wit/workItems/$id/revisions?api-version=7.1-preview.3"
    $revisions = Invoke-RestMethod -Uri $revUrl -Headers $headers

    for ($i = 1; $i -lt $revisions.count; $i++) {
        $prev = $revisions.value[$i - 1]
        $curr = $revisions.value[$i]

        $prevState = $prev.fields.'System.State'
        $currState = $curr.fields.'System.State'
        $changedDate = Get-Date $curr.fields.'System.ChangedDate'
        $title = $curr.fields.'System.Title'
        $workItemType = $curr.fields.'System.WorkItemType'
        $url = "https://dev.azure.com/$organization/$project/_workitems/edit/$id"

        if (
            $prevState -eq $fromState -and
            $currState -eq $toState -and
            $changedDate -ge (Get-Date).AddDays(-$daysBack)
        ) {
            $results += [PSCustomObject]@{
                ID             = $id
                URL            = $url
                Title          = $title
                WorkItemType   = $workItemType
                PreviousState  = $prevState
                CurrentState   = $currState
                ChangedDate    = $changedDate
            }
        }
    }
}

# ================================
# Step 3: Export Results
# ================================
if ($results.Count -gt 0) {
    $results | Export-Csv -Path $outputCsvPath -NoTypeInformation
    Write-Output "Exported results to $outputCsvPath"
} else {
    Write-Output "No matching state transitions found in the specified period."
}

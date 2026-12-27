# Captions can contain several resource references and already formatted user data.
# Model IDs, editable paths, checked states and row identities survive a language change.
$script:Resources = @{
    ru = (Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $PSScriptRoot '../Locales/ru.json') | ConvertFrom-Json)
    en = (Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $PSScriptRoot '../Locales/en.json') | ConvertFrom-Json)
}
$script:UiOptions = [hashtable]::Synchronized(@{Language='ru'})
$script:CaptionBindings = New-Object 'System.Runtime.CompilerServices.ConditionalWeakTable[object,hashtable]'
function Get-UiText([string]$text) {
    if (-not $text.Contains('⟦')) { return $text }
    $catalog = $script:Resources[$script:UiOptions.Language]
    return [regex]::Replace($text, '⟦([A-Za-z0-9]+)⟧', {
        param($match)
        $property = $catalog.PSObject.Properties[$match.Groups[1].Value]
        if (-not $property) { return $match.Value }
        return $property.Value
    })
}
function Update-Caption($element,[string]$property = 'Text') {
    $value = [string]$element.$property
    $binding = $null
    if ($script:CaptionBindings.TryGetValue($element,[ref]$binding)) {
        if ($value -ne $binding.Rendered) { $binding.Source = $value }
    } elseif ($value.Contains('⟦')) {
        $binding = @{Source=$value; Rendered=$value}
        $script:CaptionBindings.Add($element,$binding)
    } else { return }
    $binding.Rendered = Get-UiText $binding.Source
    if ($value -cne $binding.Rendered) { $element.$property = $binding.Rendered }
}
function Update-LocalizedControls($control,[switch]$Initialize) {
    if ($control -is [Windows.Forms.ListView]) {
        foreach ($column in $control.Columns) { Update-Caption $column }
        if ($control -eq $script:lvD) {
            if ($script:ChangingLanguage -and $control.Groups.Count) {
                Update-DuplicateCaptions $control
            }
            return
        }
        foreach ($group in $control.Groups) { Update-Caption $group Header }
        foreach ($row in $control.Items) { foreach ($cell in $row.SubItems) { Update-Caption $cell } }
    } elseif ($control -is [Windows.Forms.Label] -or $control -is [Windows.Forms.Button] -or
              $control -is [Windows.Forms.Form] -or $control -eq $tips) {
        Update-Caption $control
        if ($Initialize) { $control.Add_TextChanged({ param($sender,$eventArgs) Update-Caption $sender }) }
    }
    foreach ($child in $control.Controls) { Update-LocalizedControls $child -Initialize:$Initialize }
}
function Set-UiLanguage([ValidateSet('ru','en')][string]$name) {
    $script:UiOptions.Language = $name
    $script:ChangingLanguage = $true
    try { Update-LocalizedControls $form } finally { $script:ChangingLanguage = $false }
    if ($script:LogHistory.Count) { $script:txtLog.Text = Get-UiText (($script:LogHistory -join [Environment]::NewLine) + [Environment]::NewLine) }
    if ($script:MaintenanceHistory.Count) { $script:txtMaintOut.Text = Get-UiText (($script:MaintenanceHistory -join [Environment]::NewLine) + [Environment]::NewLine) }
    Update-LanguagePicker
    Update-WindowLayout
    Show-UpdateBanner
    Update-HomeLayout
    $menu.Invalidate()
    Set-Setting 'language' $name
}

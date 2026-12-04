Get-Command Invoke-WebRequest | Out-Null

function Invoke-DashboardRequest {
  param(
    [Parameter(Mandatory)][string]$Uri,
    [string]$Method = 'GET',
    [hashtable]$Headers,
    [Microsoft.PowerShell.Commands.WebRequestSession]$WebSession,
    [string]$ContentType,
    [string]$Body
  )
  $arguments = @{ Uri = $Uri; Method = $Method; UseBasicParsing = $true }
  if ($Headers) { $arguments.Headers = $Headers }
  if ($WebSession) { $arguments.WebSession = $WebSession }
  if ($ContentType) { $arguments.ContentType = $ContentType }
  if ($PSBoundParameters.ContainsKey('Body')) { $arguments.Body = $Body }
  try {
    return Invoke-WebRequest @arguments
  } catch [System.Net.WebException] {
    $http = $_.Exception.Response
    if (-not $http) { throw }
    $reader = New-Object System.IO.StreamReader($http.GetResponseStream())
    try { $text = $reader.ReadToEnd() } finally { $reader.Dispose() }
    return [pscustomobject]@{
      StatusCode = [int]$http.StatusCode
      Content = $text
      Headers = $http.Headers
    }
  }
}

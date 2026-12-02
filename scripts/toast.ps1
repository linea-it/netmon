# Mostra um toast do Windows. Chamado por toast-subscriber.sh via powershell.exe
# (Windows PowerShell 5.1). Titulo e mensagem chegam em Base64/UTF-8 para
# preservar acentos e emojis. Manter este arquivo em ASCII.
param(
    [Parameter(Mandatory = $true)][string]$TitleB64,
    [Parameter(Mandatory = $true)][string]$MessageB64
)

$title = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($TitleB64))
$message = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($MessageB64))
if ($message.Length -gt 500) { $message = $message.Substring(0, 500) + '...' }

[void][Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime]
[void][Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom.XmlDocument, ContentType = WindowsRuntime]

$t = [Security.SecurityElement]::Escape($title)
$m = [Security.SecurityElement]::Escape($message)
$xml = New-Object Windows.Data.Xml.Dom.XmlDocument
$xml.LoadXml("<toast scenario=`"reminder`"><visual><binding template=`"ToastGeneric`"><text>$t</text><text>$m</text></binding></visual><actions><action content=`"Dismiss`" arguments=`"dismiss`" activationType=`"system`"/></actions></toast>")

# AppId do proprio Windows PowerShell: ja e registrado, entao o toast aparece sem setup.
$appId = '{1AC14E77-02E7-4E5D-B744-2EB1AE5198B7}\WindowsPowerShell\v1.0\powershell.exe'
$toast = New-Object Windows.UI.Notifications.ToastNotification $xml
[Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier($appId).Show($toast)

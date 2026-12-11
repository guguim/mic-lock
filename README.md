# mic-lock

Mantém o volume do microfone padrão do Windows travado em um valor fixo (padrão: 75%).
O script checa a cada 0,5 s e corrige se algum app mexer no ganho.

## Uso rápido

Ajusta uma vez e sai:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\mic-lock.ps1 -Once
```

Fica rodando e mantendo o valor (outro valor: `-Target 80`):

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\mic-lock.ps1
```

## Restaurar depois de formatar

1. Clone o repositório:

```powershell
git clone https://github.com/guguim/mic-lock.git
cd mic-lock
```

2. Registre a tarefa agendada que inicia no logon (oculta, sem admin):

```powershell
$script = (Resolve-Path .\mic-lock.ps1).Path
$a = New-ScheduledTaskAction -Execute "powershell.exe" -Argument "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$script`""
$t = New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME
$s = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero) -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1)
Register-ScheduledTask -TaskName "MicLock75" -Action $a -Trigger $t -Settings $s -Force
Start-ScheduledTask -TaskName "MicLock75"
```

Não mova a pasta depois de registrar a tarefa, pois ela aponta para o caminho do script.

## Remover

```powershell
Unregister-ScheduledTask -TaskName MicLock75 -Confirm:$false
```

## Dica

A causa costuma ser ajuste automático de ganho em apps (Discord, Teams, navegador, Zoom). Desative lá, e em
Configurações > Som > Propriedades do mic > Adicional, desmarque "Permitir que aplicativos assumam o controle exclusivo".

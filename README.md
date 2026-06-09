# Huawei E3372 HiLink Subnet Changer

Petit utilitaire PowerShell avec interface graphique pour modifier le sous-reseau LAN d'un modem Huawei HiLink, notamment certains Huawei E3372.

## Cas d'usage

Deux dongles Huawei HiLink identiques utilisent souvent la meme passerelle locale :

```text
192.168.8.1
```

Lorsqu'ils sont branches sur le meme PC Windows, cela cree un conflit de routage. L'objectif est de conserver un dongle sur `192.168.8.1` et de deplacer le second vers un autre reseau, par exemple :

```text
Dongle 1 : 192.168.8.1
Dongle 2 : 192.168.9.1
```

## Fonctionnalites

- Interface graphique WinForms simple ;
- lecture de la configuration DHCP actuelle ;
- validation de l'adresse IP du modem et du nouveau prefixe reseau ;
- recuperation automatique du cookie de session et du jeton CSRF HiLink ;
- modification de la passerelle LAN, de la plage DHCP et des DNS locaux ;
- journal detaille dans l'interface.

## Prerequis

- Windows ;
- Windows PowerShell 5.1 ou PowerShell compatible avec `System.Windows.Forms` ;
- un modem Huawei HiLink exposant les endpoints suivants :

```text
GET  /api/webserver/SesTokInfo
GET  /api/dhcp/settings
POST /api/dhcp/settings
```

## Utilisation

1. Debrancher tous les autres dongles Huawei.
2. Laisser connecte uniquement le dongle a modifier.
3. Telecharger le depot ou son archive ZIP.
4. Double-cliquer sur `Run-GUI.bat`.

Alternative : ouvrir PowerShell dans le dossier du script et executer :

```powershell
powershell.exe -ExecutionPolicy Bypass -File .\Huawei-E3372-Subnet-Changer.ps1
```

6. Cliquer sur **Lire la configuration**.
7. Saisir un nouveau prefixe reseau, par exemple :

```text
192.168.9
```

8. Cliquer sur **Appliquer le changement**.
9. Debrancher puis rebrancher le dongle.
10. Ouvrir la nouvelle interface Web :

```text
http://192.168.9.1
```

## Verification Windows

Apres avoir reconnecte les deux dongles, executer :

```powershell
Get-NetIPConfiguration |
    Select-Object InterfaceAlias, InterfaceIndex,
        @{Name='IPv4'; Expression={$_.IPv4Address.IPAddress}},
        @{Name='Gateway'; Expression={$_.IPv4DefaultGateway.NextHop}}
```

Resultat attendu :

```text
Dongle 1 : 192.168.8.x   passerelle : 192.168.8.1
Dongle 2 : 192.168.9.x   passerelle : 192.168.9.1
```

## Codes d'erreur frequents

| Code | Signification pratique |
|---|---|
| `125002` | session invalide ou cookie non transmis correctement |
| `100005` | requete refusee ou corps XML incompatible avec le firmware |

Les firmwares Huawei ne sont pas tous identiques. Une lecture reussie de `/api/dhcp/settings` ne garantit pas que l'ecriture soit autorisee.

## Avertissement

Cet outil modifie la configuration reseau locale du modem. Une mauvaise valeur peut rendre temporairement son interface Web inaccessible. Utilisez-le uniquement avec un seul dongle branche pendant la modification.

Le projet n'est pas affilie a Huawei.

## Licence

MIT

## Compatibility note

Version 1.0.3 fixes normal `<response>` XML replies being treated as errors when PowerShell StrictMode is enabled.

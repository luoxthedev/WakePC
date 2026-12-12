# Réveil PC (WakePC)

**Allume ton PC Windows depuis ton iPhone, où que tu sois, grâce à ta Freebox. Et surveille ses perfs en direct.**

![iOS 17+](https://img.shields.io/badge/iOS-17%2B-black?logo=apple)
![Liquid Glass](https://img.shields.io/badge/Liquid%20Glass-iOS%2026-blue)
![Windows](https://img.shields.io/badge/Windows-10%2F11-0078D4?logo=windows)
![Licence MIT](https://img.shields.io/badge/licence-MIT-green)

> Projet perso, **non affilié à Free ni à Freebox**. Il utilise l'API officielle de Freebox OS.

---

## Sommaire

- [Fonctionnalités](#fonctionnalités)
- [Comment ça marche](#comment-ça-marche)
- [Prérequis](#prérequis)
- [Installation](#installation)
  - [1. Configurer la Freebox](#1-configurer-la-freebox)
  - [2. Préparer le PC pour le Wake-on-LAN](#2-préparer-le-pc-pour-le-wake-on-lan)
  - [3. Installer l'app sur l'iPhone](#3-installer-lapp-sur-liphone)
  - [4. Installer l'agent PC (perfs + extinction)](#4-installer-lagent-pc-perfs--extinction)
  - [5. Brancher l'app sur l'agent](#5-brancher-lapp-sur-lagent)
- [Siri, Raccourcis et bouton Action](#siri-raccourcis-et-bouton-action)
- [Sécurité](#sécurité)
- [FAQ / dépannage](#faq--dépannage)
- [Compiler soi-même](#compiler-soi-même)
- [Licence et crédits](#licence-et-crédits)

---

## Fonctionnalités

### App iPhone
- **Allumer le PC** d'un appui, **même hors de chez toi** : le signal passe par l'accès à distance de ta Freebox, sans VPN.
- **État du PC** (allumé / éteint / démarrage…), basé sur la liste des appareils de la Freebox.
- **Perfs en direct** (avec l'agent PC) :
  - CPU : charge, température, fréquence, conso, charge par cœur, historique ;
  - GPU : charge, température, point chaud, mémoire vidéo, conso, ventilateur ;
  - RAM, débit réseau, espace disque, température des disques, ventilateurs, durée depuis l'allumage ;
  - **widgets réorganisables et masquables** (bouton « Personnaliser » ou appui long sur une carte).
- **Éteindre, redémarrer, mettre en veille** le PC, avec confirmation.
- **Siri, Raccourcis, Spotlight et bouton Action** : « Allume mon PC avec Réveil PC », « Éteins mon PC avec Réveil PC »…
- **Bannière « ⚠️ Mise à jour disponible »** quand une nouvelle release sort, avec le lien de téléchargement (la croix permet de masquer cette version ou de la rappeler à la prochaine ouverture).
- Interface **Liquid Glass** sur iOS 26 (verre dépoli classique sur iOS 17-18), fond animé selon l'état, retours haptiques.

### Agent PC (Windows)
- Petit programme discret avec une **icône près de l'horloge**. Clic droit : copier le code d'accès, chercher une mise à jour, ouvrir le journal, arrêter.
- **Démarre tout seul** à l'ouverture de session.
- **Se met à jour tout seul** depuis les releases GitHub.
- Lit les capteurs avec [LibreHardwareMonitor](https://github.com/LibreHardwareMonitor/LibreHardwareMonitor).

---

## Comment ça marche

```
                 Internet (HTTPS, API Freebox OS)
 ┌─────────┐   ───────────────────────────────▶   ┌─────────┐   paquet magique    ┌──────┐
 │ iPhone  │                                     │ Freebox │ ──────────────────▶ │  PC  │
 │ (app)   │                                     └─────────┘  UDP 9, broadcast   │      │
 │         │                                                                     │      │
 │         │   ── Tailscale (tunnel chiffré) ──▶  agent PC, port 47115 ──────────▶│      │
 └─────────┘      perfs + éteindre / veille                                      └──────┘
```

- **Allumer** : l'app demande à la Freebox (API officielle, en HTTPS) d'envoyer un *paquet magique* Wake-on-LAN sur ton réseau. Marche de partout, pas besoin d'être sur le Wi-Fi.
- **Perfs et extinction** : un PC éteint ne peut rien répondre, donc ces fonctions passent par l'agent installé sur le PC. L'iPhone le joint via [Tailscale](https://tailscale.com), un VPN gratuit entre tes appareils.

---

## Prérequis

| | |
|---|---|
| **Freebox** | Une Freebox avec Freebox OS et son API (Delta, Pop, Ultra, Revolution…), avec l'accès à distance activé. |
| **PC** | Windows 10 ou 11, **branché en Ethernet** (le Wake-on-LAN en Wi-Fi est très rarement supporté), carte mère et carte réseau compatibles Wake-on-LAN. |
| **iPhone** | iOS 17 ou plus récent. Liquid Glass à partir d'iOS 26. |
| **Tailscale** | Uniquement pour les perfs et l'extinction : à installer sur le PC et l'iPhone, avec le même compte. |
| **Sideload** | Un ordi avec [Sideloadly](https://sideloadly.io) ou [AltStore](https://altstore.io) pour installer l'IPA (pas besoin de compte développeur payant). |

---

## Installation

Télécharge tout dans la [dernière release](../../releases/latest) :
- `WakePC.ipa` : l'app iPhone ;
- `WakePCAgent.zip` : l'agent PC, avec ses scripts d'installation.

### 1. Configurer la Freebox

Dans **Freebox OS** (http://mafreebox.freebox.fr) :

1. **Accès à distance** : Paramètres de la Freebox › Mode avancé › **Gestion des accès**. Active l'accès à distance sécurisé (HTTPS) et note le **port**.
2. **Nom de domaine** : dans le même menu, onglet *Nom de domaine*, choisis un nom (ex. `monnom.freeboxos.fr`) et active le certificat TLS. L'app s'y connecte de partout.
3. **Bail DHCP statique** (conseillé) : Paramètres › DHCP › Baux statiques, pour donner une IP fixe au PC. Son *adresse MAC* figure dans *Périphériques réseau*.

L'autorisation de l'app se fait ensuite au premier lancement, voir l'étape 3.

### 2. Préparer le PC pour le Wake-on-LAN

C'est l'étape qui pose le plus de problèmes. Voici la check-list complète, tirée d'un vrai dépannage.

**BIOS / UEFI** (le nom des options change selon les cartes mères) :
- **ErP / EuP Ready** : *Désactivé*. Sinon la carte réseau n'est plus alimentée quand le PC est éteint.
- **Wake on LAN / Resume by PCI-E / Power On by PCIe** : *Activé*.
- Exemple MSI : *Settings › Advanced › Power Management Setup* (ErP) et *Settings › Advanced › Wake Up Event Setup* (Resume By PCI-E Device). Enregistre avec F10.

**Windows** (PowerShell en administrateur) :

```powershell
# Désactive l'hibernation et le « démarrage rapide », qui empêchent souvent le réveil depuis l'arrêt
powercfg /h off
```

**Carte réseau** (Gestionnaire de périphériques › carte Ethernet › Propriétés) :
- Onglet **Gestion de l'alimentation** : coche *Autoriser ce périphérique à sortir l'ordinateur du mode veille* et *N'autoriser que les paquets magiques*.
- Onglet **Avancé** :
  - *Réveil sur Magic Packet* (Wake on Magic Packet) = **Activé** ;
  - *Ethernet à économie d'énergie* / *Energy Efficient Ethernet* = **Désactivé** ;
  - *WoL & Shutdown Link Speed* = **pas de ralentissement** (sinon la liaison passe à 10 Mb/s et certaines box ne la gardent pas).

Pour les cartes **Realtek**, tout ça se règle en une fois :

```powershell
Set-NetAdapterAdvancedProperty -Name "Ethernet" -RegistryKeyword "WolShutdownLinkSpeed" -RegistryValue 2
Set-NetAdapterAdvancedProperty -Name "Ethernet" -RegistryKeyword "*EEE" -RegistryValue 0
Set-NetAdapterAdvancedProperty -Name "Ethernet" -RegistryKeyword "PowerSavingMode" -RegistryValue 0
```

(Remplace `"Ethernet"` par le nom de ta carte, visible avec `Get-NetAdapter`.)

**Mets à jour le pilote réseau.** C'est souvent LA cause : un pilote Realtek de 2020 empêchait tout réveil alors que tous les réglages étaient bons. Le pilote récent (site du fabricant de la carte mère ou de Realtek) a tout débloqué.

```powershell
Get-NetAdapter | Select Name, DriverVersion, DriverDate   # version et date du pilote
powercfg /devicequery wake_armed                          # la carte réseau doit apparaître
```

**Teste dans l'ordre** : d'abord depuis la **veille**, puis depuis l'**arrêt complet**.

**Diagnostic avancé** : pour vérifier que le paquet magique arrive bien jusqu'au PC (PC allumé, PowerShell admin) :

```powershell
pktmon filter add -m ff:ff:ff:ff:ff:ff -t UDP
pktmon start --capture --pkt-size 0
# ... appuie sur le bouton dans l'app, puis :
pktmon stop
pktmon format PktMon.etl -o capture.txt
pktmon filter remove
```

Dans `capture.txt`, cherche une ligne vers `…255.9: UDP, length 102`. C'est le paquet magique (UDP port 9, 102 octets) envoyé par la Freebox.
- **Il est là mais le PC ne se réveille pas** : le problème vient du PC (BIOS, pilote, réglages ci-dessus), pas de l'app ni de la Freebox.
- **Il n'est pas là** : vérifie le câble, le port, ou un éventuel répéteur ou CPL entre la box et le PC.

### 3. Installer l'app sur l'iPhone

1. Installe `WakePC.ipa` avec **Sideloadly** ou **AltStore**, avec ton identifiant Apple.
2. Avec un compte Apple gratuit, l'app doit être **réinstallée tous les 7 jours** (AltStore peut le faire automatiquement).
3. **Pour mettre à jour, installe par-dessus** l'ancienne version, sans la supprimer, avec le **même identifiant Apple** et sans changer le Bundle ID. Tu gardes ainsi l'autorisation Freebox.

**Premier lancement** (à faire **à la maison**, connecté au Wi-Fi de la Freebox) :
1. Entre l'adresse de ta Freebox (le nom de domaine de l'étape 1) et le port d'accès à distance.
2. Appuie sur **Demander l'autorisation**, puis **valide sur l'écran du Freebox Server** (flèche droite puis OK).
3. Dans Freebox OS › Paramètres › Gestion des accès › **Applications**, ouvre *Réveil PC* et coche **« Modification des réglages de la Freebox »**. Ce droit est obligatoire pour envoyer le Wake-on-LAN, sinon l'app affiche « Droits insuffisants ».
4. Choisis ton PC dans la liste des appareils de la Freebox, ou tape son nom et son adresse MAC.

### 4. Installer l'agent PC (perfs + extinction)

1. Installe **Tailscale** sur le PC et sur l'iPhone, avec le même compte.
2. Dézippe `WakePCAgent.zip` et double-clique sur **`install.bat`**. Accepte la demande d'administrateur (UAC). Le script :
   - installe l'agent dans `C:\Program Files\WakePCAgent` ;
   - installe le pilote **PawnIO** (températures CPU et ventilateurs) ;
   - ouvre le port **47115** dans le pare-feu, **uniquement pour Tailscale** (`100.64.0.0/10`) ;
   - lance l'agent à chaque ouverture de session ;
   - affiche à la fin **l'adresse Tailscale du PC, le port et le code d'accès**.
3. **Redémarre le PC une fois** pour que PawnIO fonctionne (température CPU).

Le journal d'installation est dans `install.log`, à côté du script. Pour tout enlever : `uninstall.bat`.

> Les stats n'arrivent qu'une fois ta session Windows ouverte. Depuis la veille, c'est immédiat.

### 5. Brancher l'app sur l'agent

Dans l'app : menu **⋯ › Réglages des perfs**, puis :
- **Adresse** : l'adresse Tailscale du PC (`100.x.x.x`) ou, mieux, son nom MagicDNS (`monpc.tailxxxx.ts.net`) ;
- **Port** : `47115` ;
- **Code d'accès** : affiché par `install.bat`. Tu peux aussi le copier par clic droit sur l'icône › *Copier le code d'accès* ;
- puis **Tester la connexion**.

**Pour que Tailscale s'allume tout seul**, iOS n'autorisant pas une app à allumer le VPN d'une autre :
1. Utilise le **nom MagicDNS** (`*.ts.net`) comme adresse.
2. Dans l'app Tailscale : photo de profil › **VPN On Demand** › active-le.

iOS connecte alors Tailscale automatiquement dès que l'app contacte le PC.

**Solution de secours** : crée dans l'app Raccourcis un raccourci nommé **« Activer Tailscale »**, contenant l'action Tailscale **Connect**. Quand le PC est injoignable, l'app propose un bouton qui le lance.

---

## Siri, Raccourcis et bouton Action

Disponibles automatiquement après l'installation :

| Action | Exemple de phrase |
|---|---|
| Allumer le PC | « Allume mon PC avec Réveil PC » |
| Éteindre le PC | « Éteins mon PC avec Réveil PC » |
| Mettre en veille | « Mets mon PC en veille avec Réveil PC » |
| Redémarrer | « Redémarre mon PC avec Réveil PC » |
| État du PC | « État de mon PC avec Réveil PC » |

Éteindre, veille et redémarrage **demandent toujours une confirmation**. Les actions sont aussi dans l'app **Raccourcis** : bouton Action, automatisations (ex. allumer le PC en arrivant à la maison), widgets Raccourcis…

---

## Sécurité

- **Pas de serveur tiers** : l'app parle directement à ta Freebox (API officielle, HTTPS) et à ton PC (via Tailscale). Aucune donnée n'est envoyée ailleurs.
- **Clé Freebox** : stockée dans le **trousseau iOS**. Ses droits se gèrent (et se révoquent) dans Freebox OS › Gestion des accès › Applications.
- **Agent PC** :
  - chaque requête exige un **code d'accès**, généré au hasard à l'installation et lisible seulement par les administrateurs du PC ;
  - le port 47115 n'est ouvert que pour les adresses **Tailscale** ;
  - le trafic entre l'iPhone et le PC passe dans le **tunnel chiffré** de Tailscale.
- **Mises à jour de l'agent** : il ne télécharge que des releases de ce dépôt, vérifie le fichier (taille, en-tête, empreinte SHA-256 fournie par GitHub) et garde l'ancienne version en cas d'échec.
- L'agent tourne avec les droits administrateur : c'est nécessaire pour lire les capteurs (températures, ventilateurs) et pour éteindre le PC.

---

## FAQ / dépannage

**L'app dit « Allumé » alors que je viens d'éteindre le PC.**
La Freebox garde l'appareil « joignable » un moment après l'extinction. L'app considère le PC éteint s'il n'a pas répondu depuis ~90 secondes : attends un peu.

**Le PC ne se réveille pas.**
Reprends la [check-list Wake-on-LAN](#2-préparer-le-pc-pour-le-wake-on-lan) : BIOS (ErP), `powercfg /h off`, réglages et **pilote** de la carte réseau. Teste d'abord depuis la veille. Si l'app affiche « Droits insuffisants », coche « Modification des réglages de la Freebox » pour l'app dans Freebox OS.

**« PC injoignable » dans les perfs.**
Tailscale doit être actif sur l'iPhone et sur le PC, et ta session Windows ouverte. Vérifie l'adresse et le code dans *Réglages des perfs*, puis utilise *Tester la connexion*.

**La température CPU est vide.**
Le pilote PawnIO est nécessaire : relance `install.bat` puis **redémarre le PC**.

**L'app me redemande l'autorisation Freebox après une mise à jour.**
Installe la nouvelle IPA **par-dessus** l'ancienne, avec le même identifiant Apple. L'autorisation ne peut se valider que devant le Freebox Server.

**Je ne trouve pas l'icône de l'agent.**
Elle est peut-être cachée dans la flèche **^** à côté de l'horloge. Glisse-la dans la barre des tâches pour la garder visible.

**Comment mettre à jour l'agent ?**
Il le fait seul, 2 minutes après son démarrage puis toutes les 6 heures. Pour forcer : clic droit sur l'icône › *Rechercher une mise à jour*.

---

## Compiler soi-même

Tout est compilé par **GitHub Actions**, sans Mac ni PC de dev :

| Workflow | Rôle |
|---|---|
| `.github/workflows/build.yml` | App iOS : runner `macos-26`, **Xcode 26**, projet généré par [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`project.yml`), compilation sans signature, création de `WakePC.ipa`. |
| `.github/workflows/agent.yml` | Agent PC : runner Windows, **.NET 8**, `.exe` autonome (un seul fichier). Tests automatiques : API, refus sans code, installateur, mise à jour automatique de bout en bout. |
| `.github/workflows/release.yml` | Sur un tag `vX.Y.Z` : compile les deux et publie la release (`WakePC.ipa`, `WakePCAgent.exe`, `WakePCAgent.zip`). |

En local :

```bash
# App iOS (sur un Mac avec Xcode 26)
brew install xcodegen
xcodegen generate
open WakePC.xcodeproj

# Agent PC (Windows, SDK .NET 8)
cd agent
dotnet publish WakePCAgent.csproj -c Release -o publish
```

Pour publier une version : `git tag v3.1.0 && git push origin v3.1.0`, ou onglet Actions › Release › Run workflow. Les versions suivent une numérotation mineure (3.1, 3.2, 3.3…).

### Structure

```
WakePC/        App iOS (SwiftUI) : Freebox, agent, interface, intents Siri
Support/       Info.plist (ATS, schéma d'URL wakepc://)
agent/         Agent Windows (C#) : serveur, capteurs, icône, mises à jour, scripts d'installation
project.yml    Projet XcodeGen
```

### API de l'agent

Toutes les requêtes exigent l'en-tête `Authorization: Bearer <code d'accès>`.

| Méthode | Chemin | Rôle |
|---|---|---|
| `GET` | `/api/health` | Version et nom du PC |
| `GET` | `/api/stats` | Toutes les mesures (JSON) |
| `POST` | `/api/power?action=sleep\|restart\|shutdown` | Veille, redémarrage, extinction |

---

## Licence et crédits

Code sous licence **[MIT](LICENSE)**.

- [LibreHardwareMonitor](https://github.com/LibreHardwareMonitor/LibreHardwareMonitor) (MPL-2.0) : lecture des capteurs.
- [PawnIO](https://github.com/namazso/PawnIO) : pilote d'accès aux capteurs CPU et carte mère.
- [Tailscale](https://tailscale.com) : réseau privé entre l'iPhone et le PC.
- API [Freebox OS](https://dev.freebox.fr) : Wake-on-LAN et liste des appareils.

Freebox est une marque de Free. Ce projet n'est ni affilié à Free ni soutenu par Free.

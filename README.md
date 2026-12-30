<div align="center">

<img src="App/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon-128.png" width="96" height="96" alt="My Workstation icon" />

# My Workstation

**All your coding agents, repositories, and tasks in a single native macOS window.**

Run **Codex**, **Claude Code**, **GitHub Copilot**, **Google Antigravity**, and **OpenCode** sessions side by side with **GitHub**, **Azure DevOps**, **Microsoft Teams**, and a **full Git client** — using the official CLIs and the logins you already have on your Mac.

[![macOS 26+](https://img.shields.io/badge/macOS-26%2B-111111?style=flat-square&logo=apple&logoColor=white)](#install)
[![Swift 6](https://img.shields.io/badge/Swift-6-F05138?style=flat-square&logo=swift&logoColor=white)](#build-locally)
[![Releases](https://img.shields.io/github/v/release/dbemfica/MyWorkStation?style=flat-square&label=release)](https://github.com/dbemfica/MyWorkStation/releases)
[![MIT License](https://img.shields.io/badge/license-MIT-blue?style=flat-square)](LICENSE)

[Install](#install) · [Features](#why-use-my-workstation) · [Integrations](#integrations-and-connectors) · [Security](#privacy-and-security) · [Build](#build-locally)

</div>

---

<p align="center">
  <img src="docs/assets/demo.gif" alt="My Workstation demo switching between the Dashboard, side-by-side diff, merge, and Git graph" width="920" />
</p>

<a id="por-que-usar-o-my-workstation"></a>

## Why use My Workstation?

Switching between five terminals, browser tabs, Git clients, and task boards breaks your focus. **My Workstation** brings the entire engineering workflow together in a native app built with **Swift 6 + SwiftUI** that is fast, unobtrusive, and focused on privacy.

- **One place for all your agents:** open parallel sessions with the leading coding agents without switching windows or losing context.
- **No duplicate logins:** reuse the official CLIs already installed on your Mac and their existing authentication. Every integration is optional.
- **Multiple accounts for the same agent:** for example, use your personal and work accounts in the same app, each with its own login, quota, and usage. A conversation stays tied to the account it started with and never switches accounts on its own. [See how it works](#-multiple-accounts-for-the-same-agent).
- **From card to code without friction:** pull in a GitHub issue or an Azure Boards card from the `#` menu, refine the requirements with the agent in planning mode, and implement only after you approve.
- **Native, editable Git:** inspect the commit graph, edit diffs hunk by hunk, resolve merge conflicts in panes, and manage worktrees and stashes without leaving the app.
- **Real control over usage and costs:** track quota, usage, tokens, cache, and estimated cost by day, model, and session with `⌘U`.
- **Private by default:** the app's credentials are stored exclusively in the macOS Keychain, with no telemetry and no automatic update checks.

> **Interface language:** the app's interface is in Brazilian Portuguese. This README shows the on-screen labels in bold, followed by their English translation in parentheses.

---

## Main screens

| Unified dashboard | Editable side-by-side diff |
| :---: | :---: |
| ![My Workstation dashboard with plan, reviews, and deliveries](docs/assets/dashboard-crop.png) | ![My Workstation side-by-side diff editor](docs/assets/git-diff.png) |

| Visual conflict resolution | Commit graph and history |
| :---: | :---: |
| ![Three-pane merge resolution in My Workstation](docs/assets/git-merge.png) | ![Branch graph and commit details in My Workstation](docs/assets/git-graph.png) |

> *Screenshots generated with 100% synthetic data in the app's simulated mode.*

---

## What's included

### 🤖 Parallel multi-agent sessions
- Smooth streaming conversations with syntax highlighting, drag-and-drop attachments, and image previews.
- **Local voice dictation** using Apple's speech recognition on your Mac (audio is transcribed and discarded).
- A **Trabalhando** (Working) section in the sidebar for tracking running sessions and background tasks without losing focus on what needs your decision.
- Clear approval cards and interactive questions before the agent makes critical changes.

<a id="multiplas-contas"></a>

### 👥 Multiple accounts for the same agent
In **Configurações → Conectores** (Settings → Connectors), click **Adicionar conta** (Add account) to have more than one account in Claude Code, Codex, GitHub Copilot, or OpenCode. The login that already exists on your Mac becomes the **Principal** (Primary) account. Google Antigravity supports only one because its CLI does not keep logins separate.

**How the account is chosen**

| Situation | Account used |
| --- | --- |
| New conversation | The one chosen in the model picker. When you select an agent, the app suggests its **Padrão** (Default) account, set in **Configurações → Conectores** (Settings → Connectors), or the **Principal** (Primary) account if none has been set. |
| Conversation with prior messages | The same one used in the first turn with that agent. To use another, the app opens a new conversation without the history. |
| Parallel execution | The one the conversation already uses for each agent. For a new agent, its default account. |
| Account disconnected, removed, or signed in as a different user | None. Sending is blocked, your text is preserved, and the app asks you to take action. |

**For developers**

- `AgentAccountRef` identifies the account by the agent and account pair. The `ConnectorID` alone is not enough.
- `AgentAccountBook` stores the account records and each agent's default account. `AgentAccountsController` determines each account's connector, status, and whether it is blocked.
- `SessionsController.preferredAccount(for:in:)` chooses the suggested account, and `canSelect(_:_:)` prevents moving a conversation with turns to another account of the same agent.
- `verifyLogin(_:)` checks the login before each turn for agents that report their identity.
- `AgentProfile` defines the environment variables that isolate each additional account's folder, such as `CLAUDE_CONFIG_DIR` and `CODEX_HOME`. The primary account uses the CLI's default profile, unchanged.
- `AgentSwitchRuleTests` and `TurnLoginCheckTests` enforce these rules.

See how each CLI is isolated, along with the limits, in [docs/contas-de-agentes.md](docs/contas-de-agentes.md) (in Portuguese).

### 📋 Unified dashboard
- A centralized view of your work plan, **Aguardando minha revisão** (Awaiting my review), and **Entregas da semana anterior** (Last week's deliveries).
- Supports Azure Boards card tags, clickable metrics, and smart refresh (the plan is valid for 15 minutes and the previous week's history for 24 hours).
- Data belongs to the connected account: switching accounts or disconnecting clears everything from memory and the local cache.

### 🧭 Requirements refinement before execution
Choose a GitHub issue or an Azure Boards card from the `#` menu and select **Refinar antes de executar** (Refine before running):
1. The agent reads the card (title, description, acceptance criteria, comments, and attachment list) as third-party data.
2. It analyzes the project in planning mode, asks clarifying questions, and delivers a structured specification.
3. Implementation starts only after **Aprovar e implementar** (Approve and implement), with another check for changes to the card.
4. Optionally, you can publish the specification back to the original card (**Atualizar card original**, Update original card) after reviewing the diff.

See all the details and limits in [docs/refinamento-de-requisitos.md](docs/refinamento-de-requisitos.md) (in Portuguese).

### 🔀 Full built-in Git client
- Visual branch and commit graph, per-file history, and branch comparison.
- Side-by-side/unified diff editor with per-hunk actions.
- Visual merge conflict resolution in panes.
- **Stash**, **worktree**, and remote management with an always-visible status bar.

### 📥 **Entrada** (Inbox) and **Uso** (Usage, `⌘U`)
- Centralize mentions, notifications, and pending reviews from GitHub, Azure DevOps, and Microsoft Teams.
- Track token usage, cache, and estimated cost by day, model, and session in a dedicated panel.
- With multiple accounts, see the quota and usage of each one separately.

---

<a id="integracoes-e-conectores"></a>

## Integrations and connectors

All integrations are **optional** and independent. Claude Code, Codex, GitHub Copilot, and OpenCode support [multiple accounts](#-multiple-accounts-for-the-same-agent):

| Type | Connector | How it connects |
| --- | --- | --- |
| Agent | **Codex (OpenAI)** | Official `codex app-server` CLI, with ChatGPT login |
| Agent | **Claude Code (Anthropic)** | Official `claude` CLI (`stream-json`), with `claude.ai` login |
| Agent | **GitHub Copilot** | GitHub Copilot CLI, with the CLI's own login |
| Agent | **Google Antigravity** | Official `agy` CLI, with Google login in the CLI itself |
| Agent | **OpenCode** | Official `opencode` CLI, with the provider configured in the CLI |
| Service | **GitHub** | Repositories, Issues, Pull Requests, and Actions via `gh` |
| Service | **Azure DevOps** | Boards, Repos, and Pipelines via REST API with a PAT in the Keychain |
| Service | **Microsoft Teams** | Mentions, chats, and channels via Microsoft Graph (MSAL) |

---

<a id="instalar"></a>

## Install

Requires **macOS 26** or later on a Mac with Apple silicon or an Intel processor.

1. Download the latest `.dmg` file from [Releases](https://github.com/dbemfica/MyWorkStation/releases).
2. Open the DMG and drag **My Workstation** to **Applications**.
3. Open the app.

> **First launch without notarization:** if a version is not notarized by Apple, the release page says so. In that case, try to open the app once, then allow it in **System Settings → Privacy & Security → Open Anyway**.

To verify the integrity of the download, also download the `.sha256` file and run this in the same folder:

```bash
shasum -a 256 -c MyWorkstation-*.dmg.sha256
```

### Update

Open **Configurações → Aplicativo** (Settings → Application) and click **Buscar atualizações** (Check for updates). The app downloads and prepares the new signed version; to finish, click **Reiniciar e atualizar** (Restart and update). The app never checks for updates unless you click.

*Versions up to 0.1.1 do not have this feature and must be updated manually using the DMG.*

---

<a id="privacidade-e-seguranca"></a>

## Privacy and security

My Workstation was designed for use with public repositories and in demanding environments:

- **Credentials exclusively in the macOS Keychain:** tokens and PATs managed by the app (such as the Azure DevOps PAT) never go into preferences, saved state, logs, or local files.
- **Shared login preserved:** in CLI-based integrations, the app does not copy or persist your credentials. Disconnecting ends only the local integration.
- **Isolated accounts:** each additional agent account uses its own profile folder, and the CLI manages the login. If an account becomes unavailable, nothing is sent through another one.
- **Isolated networking and processes:** authenticated requests validate the allowed destination and use HTTPS without cookies or disk cache, and child processes go through environment sanitization.
- **Signed updates:** the `appcast.xml` and the DMG are verified with a Sparkle signature before extraction.

See [SECURITY.md](SECURITY.md) (in Portuguese) for where local data is stored and how to report a vulnerability privately.

---

<a id="compilar"></a>

## Build locally

Requires **Xcode 27** and **XcodeGen**.

```bash
brew install xcodegen gitleaks
scripts/install-hooks.sh
scripts/build-release.sh
```

The compiled application is located in `build/Release/`. To open the project in Xcode, run `xcodegen generate` and open `MyWorkstation.xcodeproj`.

Code, architecture, performance, and testing conventions are documented in [AGENTS.md](AGENTS.md) (in Portuguese).

---

<details>
<summary><strong>Publish a new version (maintainers)</strong></summary>

With the update key configured and a clean local `main` branch, run:

```bash
scripts/release.sh
```

1. The script suggests the next version based on the latest tag and shows the release description for editing.
2. After you confirm, it updates `CFBundleShortVersionString` and `CFBundleVersion`, commits, and creates the tag.
3. The DMG and `appcast.xml` are generated on this Mac from the tagged commit. If anything fails, the commit and tag are undone and nothing goes to GitHub. macOS may ask for access to the Sparkle key: choose **Allow**.
4. The script pushes `main` and the tag and creates a **draft** in Releases with the files.
5. Download the DMG from the draft, test it, and confirm publication by marking the version as **Latest**.

Tests run on PRs; if anything landed on `main` without a PR, run `scripts/test.sh` first.

| Command | Purpose |
| --- | --- |
| `scripts/release.sh --dry-run` | Only shows the version and description |
| `scripts/release.sh --finish v<version>` | Resumes an already pushed tag using the existing draft or by generating the files locally |
| `scripts/release.sh --actions` | Generates the DMG in GitHub Actions using the [release.yml](.github/workflows/release.yml) workflow (can be combined with `--finish`) |

To rehearse without creating a version, use `scripts/build-release.sh` and then `scripts/package-dmg.sh`.

### Update key

The app only installs updates signed with the project's key. Set it up once, after building:

1. Run `build/DerivedData/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_keys`. The private key is stored in your Keychain, and the command displays the public key.
2. Copy the public key to `SUPublicEDKey` in `project.yml` and run `xcodegen generate`.
3. Export the private key with `-x` to a location outside the repository, store it in a password manager, and delete the file. For `--actions`, add its contents as `SPARKLE_PRIVATE_KEY` in GitHub Actions.

Do not lose this key: without it and without a Developer ID certificate, installed apps will no longer accept updates.

### Sign and notarize

Without a certificate, the DMG is ad hoc signed (macOS blocks the first launch and asks for Keychain access again with each version). With the Apple Developer Program, provide `SIGN_IDENTITY`, `NOTARY_KEY_PATH`, `NOTARY_KEY_ID`, and `NOTARY_ISSUER_ID` to `scripts/release.sh` (details in `scripts/package-dmg.sh`).

For `--actions`, add the five secrets in **Settings → Secrets and variables → Actions**:

| Secret | Contents |
| --- | --- |
| `MACOS_CERTIFICATE_P12` | **Developer ID Application** certificate with its private key, exported as `.p12` and Base64-encoded |
| `MACOS_CERTIFICATE_PASSWORD` | Password for the `.p12` |
| `NOTARY_KEY_P8` | Contents of the `.p8` for an App Store Connect team key |
| `NOTARY_KEY_ID` | ID of that key |
| `NOTARY_ISSUER_ID` | Issuer ID |

The certificate holder's name is visible in the app's signature.

</details>

---

## License

Distributed under the [MIT](LICENSE) license. Third-party trademarks and logos are not covered by it, and the project is not affiliated with the companies mentioned. See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

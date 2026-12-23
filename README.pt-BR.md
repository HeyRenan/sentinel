# Sentinel

![Sentinel](docs/banner.png)

[![CI](https://github.com/HeyRenan/sentinel/actions/workflows/ci.yml/badge.svg)](https://github.com/HeyRenan/sentinel/actions/workflows/ci.yml)
&nbsp;[![Status: Beta](https://img.shields.io/badge/status-beta-orange.svg)](https://github.com/HeyRenan/sentinel/releases)
&nbsp;[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
&nbsp;[![macOS 15+](https://img.shields.io/badge/macOS-15%2B-000000.svg)](https://www.apple.com/macos/)
&nbsp;[![Swift 6](https://img.shields.io/badge/Swift-6-F05138.svg)](https://swift.org)

[English](README.md) · [Português](README.pt-BR.md)

Monitor de segurança de endpoint e **vigilância de ausência** para macOS, leve e em processo único, escrito em Swift e SwiftUI nativos. Ele avisa se alguém mexeu no seu Mac fora do expediente ou alterou a persistência e a postura de segurança do sistema.

> **Beta Público (`v0.1.0-beta.1`)**: O Sentinel está em fase beta aberta. O monitoramento nativo, a vigilância de ausência e a cadeia SHA-256 estão funcionais; feedbacks e relatos de bugs são bem-vindos em [Issues](https://github.com/HeyRenan/sentinel/issues).

Sem Electron, sem runtime Python, sem daemon root e sem telemetria.

![Sentinel Resumo](docs/screenshots/summary.png)

## Por que criei o Sentinel

Criei o Sentinel por causa de uma preocupação real com acesso inesperado envolvendo SSH e Wake-on-LAN no meu Mac. Eu queria um app simples na barra de menus para responder uma pergunta direta: alguém mexeu ou acessou essa máquina enquanto eu não estava?

Durante o desenvolvimento cortei de propósito o que gerava ruído ou superfície desnecessária: scan ativo de sub-rede LAN/ARP, loops de captura de tela em segundo plano e daemon com privilégio root. Manter tudo em um único processo Swift sem root deixa o app mais leve e mais fácil de auditar.

## Recursos

- **Vigilância de ausência e expediente**: janela de horário e dias úteis configuráveis (incluindo turnos noturnos), mais toggle **Modo ausente** em 1 clique pela barra de menus ou tela Resumo. Suprimido automaticamente enquanto o painel está desbloqueado com você no Mac.
- **Detecção de acesso físico**: alertas orientados a eventos (`0%` de polling) para desbloqueio de tela, saída do repouso, boot fora do expediente (`kern.boottime` / `kern.bootsessionuuid`), conexão de USB/pendrive/SSD externo e falhas repetidas de senha no painel.
- **Persistência em tempo real e confiança por assinatura**: watchers `kqueue` em `/Library/LaunchDaemons`, `/Library/LaunchAgents`, `~/Library/LaunchAgents`, `/etc/hosts` e `~/.ssh/authorized_keys`, validando binários em processo via `Security.framework` (`Apple`, `Developer ID`, `Ad-hoc`, `Sem assinatura`, `Inválida`) com confiança em 1 clique.
- **Postura do sistema e hardening rápido**: acompanha FileVault, SIP, Gatekeeper, Application Firewall, Acesso Remoto (SSH), Compartilhamento de Tela (ARD) e Wake-on-LAN com controles rápidos e encerramento de emergência SSH.
- **Inspetor de rede por processo**: aba **Rede** sob demanda (faz polling apenas enquanto aberta) listando portas em escuta e conexões TCP com nome do processo, PID e assinatura digital — com ações *Revelar no Finder* e *Encerrar processo*.
- **Cadeia de auditoria SHA-256 e exportação**: log sequencial em `sentinel.jsonl` verificável no app ou via CLI, proteção opcional `sappnd` somente-anexo e exportação de relatório (`.txt`) com status ao vivo da cadeia.
- **Bloqueio local e Touch ID**: proteção opcional com PBKDF2-SHA256 (200 mil iterações, comparação em tempo constante, backoff progressivo) salva no Keychain do macOS, com Touch ID via `LocalAuthentication`, bloqueio automático ao travar ou suspender o Mac e alerta crítico via `kqueue` se `config.json` ou `panel.auth` legado for alterado ou apagado fora do app.
- **Interface bilíngue (EN / PT-BR)**: segue o idioma do macOS automaticamente ou permite escolher manualmente em **Configurações**.

![Sentinel Inspetor de Rede](docs/screenshots/network.png)

## Modelo de severidade

Todos os detectores seguem uma única escala `0–100` calibrada para evitar falsos positivos (VPNs comuns como `openvpn`/`ovpnagent`/`wireguard-go` e scripts do Homebrew em portas web `80`/`443`/`8080`/`8443` não geram alertas desnecessários):

| Nível | Score | Gatilhos típicos |
|---|---|---|
| **Crítico** | `80–100` | Desbloqueio de tela em ausência, alteração em `/etc/hosts` ou `~/.ssh/authorized_keys`, novo admin, SSH/ARD ativado, Firewall desligado, binário sem assinatura em `/tmp` ou `Downloads`, `>= 3` falhas de senha |
| **Aviso** | `40–79` | Boot ou wake fora do expediente, montagem de USB/drive externo, novo LaunchAgent `Developer ID`, túnel reverso (`ngrok`, `cloudflared`, `frpc`), alteração em `crontab`/login hook, shell em porta não-web |
| **Info** | `0–39` | Atualização de item confiável, inicialização de baseline, confirmações do proprietário, rotação de logs |

## Modelo de ameaça e limitações

O Sentinel é uma camada local de detecção sem privilégios root, não uma proteção em nível de kernel:

- **Pode ser encerrado pelo seu usuário ou por `root`**: como roda como `LaunchAgent` de usuário, tanto `root` quanto qualquer pessoa com acesso ao shell do seu próprio usuário no macOS (inclusive via SSH) consegue parar ou descarregar o app sem senha.
- **Imutabilidade de log depende de `sappnd`**: sem o passo opcional `sudo ./scripts/protect-logs.sh`, sua própria conta de usuário consegue editar ou apagar `sentinel.jsonl`.
- **Ainda sem alerta fora do Mac**: nesta beta os avisos são locais (notificações do macOS e arquivo de log); um canal opcional externo (ex.: SMTP com senha de app no Keychain) ainda não está implementado.
- **Detecção de alteração de config enquanto ativo**: `kqueue` dispara alerta crítico se `config.json` ou `panel.auth` legado for alterado fora do app enquanto o Sentinel estiver rodando.

Veja mais detalhes em [SECURITY.md](SECURITY.md).

## Por que é leve

Medido em Apple Silicon (build release):

| Métrica | Sentinel |
|---|---|
| CPU em idle | `~0,0%` |
| Tamanho do app bundle | `~5,0 MB` |
| Processos em segundo plano | `1` (único `LaunchAgent` de usuário) |
| Daemons root | `0` |
| Checagens de assinatura / login / boot | APIs nativas em processo (`Security.framework`, `utmpx`, `sysctlbyname`) |
| Overhead da aba Rede | `0%` quando fechada |

## Instalação

### Requisitos

- macOS 15.0 ou superior
- Toolchain Swift 6 (Xcode Command Line Tools)

### Build e instalação

```bash
git clone https://github.com/HeyRenan/sentinel.git
cd sentinel

# Valida lint e testes unitários em Swift (-warnings-as-errors)
make check

# Compila e instala em ~/Applications/Sentinel.app
make install
```

### Opcional: assinatura local persistente

Execute uma vez antes de `make install` para manter permissões do Keychain e notificações entre rebuilds:

```bash
./scripts/setup-signing.sh
```

### Opcional: proteção append-only dos logs

Protege `sentinel.jsonl` e `sentinel.log` com a flag BSD `sappnd` (a remoção exige macOS Recovery Mode via `chflags nosappnd <file>`):

```bash
sudo ./scripts/protect-logs.sh
```

### Desinstalação

```bash
./scripts/uninstall.sh
# Ou removendo também os dados locais:
./scripts/uninstall.sh --purge-data
```

## CLI

```bash
~/Applications/Sentinel.app/Contents/MacOS/Sentinel --version
~/Applications/Sentinel.app/Contents/MacOS/Sentinel --verify-chain
~/Applications/Sentinel.app/Contents/MacOS/Sentinel --verify-chain --allow-legacy-resets
```

## Desenvolvimento e testes

```bash
make check   # plutil lint, bash -n scripts/*.sh e suíte de testes Swift
make build   # gera Sentinel.app otimizado (-O, -warnings-as-errors)
make clean   # remove Sentinel.app e .tmp/
```

[Architecture](ARCHITECTURE.md) · [Contributing](CONTRIBUTING.md) · [Security](SECURITY.md) · [License](LICENSE)

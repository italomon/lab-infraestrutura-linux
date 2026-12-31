# Laboratório de Infraestrutura Linux

Laboratório prático com **Rocky Linux** feito para estudar administração de servidores. Simula uma pequena rede de escritório com um servidor Linux e um cliente Windows, usando máquinas virtuais.

> **Status:** em andamento. Cada etapa abaixo indica o que já foi validado e o que ainda está em investigação.

## Sumário

1. [Objetivo](#objetivo)
2. [Ambiente e diagrama](#ambiente-e-diagrama)
3. [Etapas](#etapas)
4. [Problemas encontrados e soluções](#problemas-encontrados-e-soluções)
5. [O que aprendi](#o-que-aprendi)
6. [Estrutura do repositório](#estrutura-do-repositório)
7. [Próximos passos](#próximos-passos)

## Objetivo

Configurar, testar e documentar os serviços básicos de uma rede de escritório:

- Rede interna com endereçamento fixo
- **DNS e DHCP** (dnsmasq)
- **Compartilhamento de arquivos** (Samba), com usuário, grupo, firewall e SELinux
- **Backup automatizado** com Bash e cron, incluindo teste de restauração

Todo comando usado está registrado aqui, junto com os erros que apareceram e como foram resolvidos.

## Ambiente e diagrama

| Item                 | Detalhe                                                      |
| -------------------- | ------------------------------------------------------------ |
| Virtualização        | VirtualBox                                                   |
| Servidor             | Rocky Linux 10.3 (Minimal Install), 2 GB RAM, 20 GB de disco |
| Cliente              | Windows 10                                                   |
| Rede interna         | `labnet`, faixa 192.168.50.0/24                              |
| Servidor (IP fixo)   | 192.168.50.10 (interface `enp0s8`)                           |
| Cliente              | 192.168.50.20 (fixo, nos testes) ou DHCP entre .100 e .150   |
| Internet do servidor | segunda placa em NAT, usada só para baixar pacotes           |

```mermaid
flowchart LR
    C["Cliente Windows 10<br/>192.168.50.20 ou DHCP"] ---|"Rede interna labnet<br/>192.168.50.0/24"| S["Servidor Rocky Linux<br/>192.168.50.10<br/>DNS, DHCP, Samba, backup"]
    S ---|"NAT (só para dnf)"| I(("Internet"))
```

## Etapas

### 1. Rede e IP fixo no servidor

O servidor tem duas placas: NAT (internet) e rede interna `labnet`. O IP fixo foi definido na placa da rede interna (`enp0s8`).

```bash
nmcli con show                      # descobrir o NOME da conexão (não é o nome da placa)
nmcli con add type ethernet ifname enp0s8 con-name labnet \
  ipv4.addresses 192.168.50.10/24 ipv4.method manual
nmcli con up labnet
ip -br a
```

No Windows, IP fixo temporário (`192.168.50.20`, máscara `255.255.255.0`, sem gateway) e liberação do ping no firewall:

```powershell
New-NetFirewallRule -DisplayName "Permitir ping lab" -Protocol ICMPv4 -IcmpType 8 -Direction Inbound -Action Allow -Profile Any
```

Teste: `ping 192.168.50.10` no Windows e `ping -c 4 192.168.50.20` no servidor.

**Status:** validado (ping nos dois sentidos).

![IP do servidor](prints/01-ip-servidor.png)
![Ping do Windows](prints/02-ping-windows.png)

### 2. DNS e DHCP com dnsmasq

```bash
dnf install -y dnsmasq
cp /etc/dnsmasq.conf /etc/dnsmasq.conf.original
# conteúdo final do arquivo em configs/dnsmasq.conf
dnsmasq --test
firewall-cmd --permanent --add-service=dhcp
firewall-cmd --permanent --add-service=dns
firewall-cmd --reload
systemctl enable --now dnsmasq
```

Teste no Windows (após voltar a placa para IP automático):

```
ipconfig /release
ipconfig /renew
ipconfig /all
nslookup servidor.lab.local
```

Evidência no servidor: `journalctl -u dnsmasq -n 15 --no-pager` (linhas DHCPDISCOVER, DHCPOFFER e DHCPACK).

**Status:** serviço ativo (`active (running)`). Teste de concessão de IP ao Windows: [ ] a registrar.

![dnsmasq ativo](prints/03-dnsmasq-ativo.png)
![DHCP no Windows](prints/04-dhcp-windows.png)
![nslookup](prints/05-nslookup.png)

### 3. Samba (compartilhamento de arquivos)

```bash
dnf install -y samba samba-client policycoreutils-python-utils
mkdir -p /srv/samba/publico
groupadd suporte
useradd -M -s /sbin/nologin -G suporte maria
smbpasswd -a maria
chgrp suporte /srv/samba/publico
chmod 2770 /srv/samba/publico

# SELinux: marcar a pasta como compartilhamento do Samba (permanente)
semanage fcontext -a -t samba_share_t "/srv/samba/publico(/.*)?"
restorecon -Rv /srv/samba/publico
ls -dZ /srv/samba/publico

# configuração em configs/smb.conf
testparm
firewall-cmd --permanent --add-service=samba
firewall-cmd --reload
systemctl enable --now smb
```

Teste no Windows: `\\192.168.50.10\publico` com o usuário `maria`.

**Status:** conexão e login funcionando. Permissão de escrita na pasta: **em investigação** (checklist em "Problemas encontrados").

![Contexto SELinux](prints/06-samba-contexto.png)
![Samba no Windows](prints/07-samba-windows.png)

### 4. Backup automatizado com Bash e cron

Script completo em [`scripts/backup.sh`](scripts/backup.sh). O que ele faz:

- compacta a pasta do Samba e o `/etc` em um `.tar.gz` com data e hora no nome;
- confere se o arquivo gerado está íntegro (`tar -tzf`);
- registra tudo em `/var/log/backup.log` e sai com erro se algo falhar;
- apaga backups com mais de 7 dias (retenção).

```bash
mkdir -p /backup && chmod 700 /backup      # pasta só do root: o /etc tem dados sensíveis
cp scripts/backup.sh /usr/local/bin/backup.sh
chmod +x /usr/local/bin/backup.sh
/usr/local/bin/backup.sh
ls -lh /backup && cat /var/log/backup.log
```

Agendamento (todos os dias às 2h):

```bash
systemctl enable --now crond
crontab -e
# 0 2 * * * /usr/local/bin/backup.sh
crontab -l
```

**Teste de restauração** (backup só vale se restaura):

```bash
echo "arquivo de teste" > /srv/samba/publico/teste.txt
/usr/local/bin/backup.sh
rm /srv/samba/publico/teste.txt
mkdir -p /tmp/restauracao
tar -xzf "$(ls -t /backup/backup-*.tar.gz | head -1)" -C /tmp/restauracao srv/samba/publico/teste.txt
cat /tmp/restauracao/srv/samba/publico/teste.txt
```

**Status:** script pronto. Execução, restauração e agendamento: [ ] a registrar.

![Lista de backups](prints/08-backup-lista.png)
![Restauração](prints/09-restauracao.png)
![Crontab](prints/10-crontab.png)

## Problemas encontrados e soluções

Registro dos erros reais do laboratório. É a parte que mais mostra o raciocínio de diagnóstico.

### 1. "Image checksum error" ao instalar o Rocky Linux

- **Sintoma:** o instalador avisou que a ISO falhou no teste de integridade.
- **Causa provável:** download interrompido ou corrompido (ISO grande).
- **Diagnóstico:** comparar o hash do arquivo com o do `CHECKSUM` oficial.
  ```powershell
  Get-FileHash .\Rocky-10.3-x86_64-dvd.iso -Algorithm SHA256
  ```
- **Solução:** baixar a ISO novamente, sem pausar a transferência, e só criar a VM depois de o hash bater.
- **Lição:** nunca instalar com mídia que falhou na verificação.

### 2. Windows e servidor sem se enxergar (ping e porta 445 falhando)

- **Sintoma:** `Test-NetConnection 192.168.50.10 -Port 445` retornou `False`, e o ping também.
- **Diagnóstico:** se nem o ping responde, o problema é de rede, não do Samba. Passos: `ipconfig` no Windows (IP recebido), `ip -br a` no servidor, nome da rede interna nas duas VMs.
- **Solução:** IP fixo temporário no cliente (`192.168.50.20`) para validar a rede antes do DHCP, e conferência do nome `labnet` idêntico nas duas VMs.
- **Lição:** testar de baixo para cima (cabo virtual, IP, ping, porta, serviço).

### 3. `nmcli`: "conexão desconhecida enp0s8"

- **Sintoma:** `nmcli con mod enp0s8 ...` retornou erro de conexão desconhecida.
- **Causa:** `enp0s8` é o nome da **placa**; o `nmcli con mod` espera o nome da **conexão** (perfil), que era outro.
- **Solução:** `nmcli con show` para ver a coluna NOME, ou criar uma conexão nova com `nmcli con add type ethernet ifname enp0s8 con-name labnet ...`.
- **Lição:** no NetworkManager, interface e conexão são coisas diferentes.

### 4. Erro de sintaxe na linha 6 do `dnsmasq.conf`

- **Sintoma:** `dnsmasq --test` apontando erro na linha do `dhcp-range`.
- **Causa provável:** caractere estranho vindo da colagem ou campo da máscara na faixa.
- **Solução:** recriar o arquivo de uma vez com `tee`, sem comentários e sem o campo da máscara (o dnsmasq deduz da interface), e validar de novo com `dnsmasq --test`. Depois disso o serviço subiu.
- **Lição:** validar a configuração antes de reiniciar o serviço; `cat -A` mostra caracteres invisíveis.

### 5. Samba: login funciona, mas sem permissão na pasta (em investigação)

- **Sintoma:** o usuário `maria` autentica, mas o Windows informa falta de permissão.
- **Checklist de diagnóstico:**
  ```bash
  id maria                              # deve estar no grupo suporte
  ls -ld /srv/samba/publico             # drwxrws--- root suporte
  ls -dZ /srv/samba/publico             # samba_share_t
  testparm -s | grep -A8 publico
  systemctl restart smb nmb             # o grupo só vale em uma sessão nova
  tail -n 20 /var/log/samba/log.smbd
  ausearch -m avc -ts recent            # negativas do SELinux
  ```
- **Solução:** [ ] a registrar quando resolvido.

## O que aprendi

- Diagnosticar rede em camadas: placa, IP, ping, porta e só então o serviço.
- Diferença entre a interface de rede e a conexão no NetworkManager.
- Configurar o Samba respeitando firewall e **SELinux**, sem desativá-lo.
- Um backup só é confiável depois de testar a restauração.
- Documentar cada erro e sua causa economiza tempo na próxima vez.

## Estrutura do repositório

```
lab-infraestrutura-linux/
├── README.md
├── scripts/
│   └── backup.sh
├── configs/
│   ├── dnsmasq.conf
│   └── smb.conf
└── prints/
    └── (capturas dos testes)
```

## Próximos passos

- Resolver a permissão de escrita no Samba e registrar a causa
- Refazer DNS com **bind** e DHCP com **kea**
- Lab 2: Windows Server com Active Directory, GPO, DNS e DHCP
- Lab 3: GLPI para simular chamados de suporte N1/N2
- Preparação para a certificação RHCSA

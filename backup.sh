#!/bin/bash
# Backup do laboratório: pasta do Samba + configurações do sistema
set -euo pipefail

ORIGENS=("/srv/samba/publico" "/etc")
DESTINO="/backup"
RETENCAO_DIAS=7
LOG="/var/log/backup.log"
DATA=$(date +%F_%H%M)
ARQUIVO="$DESTINO/backup-$DATA.tar.gz"

log() { echo "$(date '+%F %T') $*" >> "$LOG"; }

mkdir -p "$DESTINO"
log "Iniciando backup"

if tar -czf "$ARQUIVO" "${ORIGENS[@]}" 2>>"$LOG"; then
    # confere se o arquivo gerado está íntegro
    if tar -tzf "$ARQUIVO" > /dev/null; then
        log "OK: $ARQUIVO ($(du -h "$ARQUIVO" | cut -f1))"
    else
        log "ERRO: arquivo corrompido: $ARQUIVO"; exit 1
    fi
else
    log "ERRO: falha ao criar o backup"; exit 1
fi

# apaga backups mais antigos que a retenção
find "$DESTINO" -name 'backup-*.tar.gz' -mtime +"$RETENCAO_DIAS" -delete
log "Limpeza concluída (retenção: $RETENCAO_DIAS dias)"

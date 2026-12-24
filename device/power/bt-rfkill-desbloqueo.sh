#!/bin/sh
# Desbloquea el rfkill del Bluetooth en el arranque.
#
# POR QUE EXISTE:
#   El driver wcn399x registra su rfkill YA BLOQUEADO al sondar, y el hci0 no
#   aparece hasta que armar-audio-sistema.sh carga los modulos del codec WCN399x
#   (medido: hci0 a los ~46 s del arranque, armar-audio a los ~44 s). Ademas
#   systemd-rfkill restaura el estado guardado (1 = bloqueado) en el mismo
#   instante, asi que hay carrera. Resultado sin esto: hci0 queda
#   "Soft blocked: yes" en cada arranque y el Bluetooth no existe hasta un
#   `rfkill unblock bluetooth` manual. bootmac guarda el estado del Bluetooth
#   pero NO lo restaura (solo el WLAN).
#
# QUE HACE:
#   espera a que exista /sys/class/bluetooth/hci0, desbloquea el tipo bluetooth y
#   lo REVERIFICA varias veces (por si systemd-rfkill restaura despues). Es
#   idempotente: si ya esta desbloqueado no cambia nada.
#
# COMPROMISO ACEPTADO: si se apaga el Bluetooth desde Phosh y se reinicia, vuelve
#   encendido. Dentro de una misma sesion la eleccion del usuario se respeta (la
#   unidad es oneshot, solo corre en el arranque).

set -u
MAX=90    # segundos de espera a que aparezca hci0
INTENTOS=5

i=0
while [ "$i" -lt "$MAX" ]; do
    [ -e /sys/class/bluetooth/hci0 ] && break
    i=$((i + 1))
    sleep 1
done

if [ ! -e /sys/class/bluetooth/hci0 ]; then
    logger -t bt-rfkill "hci0 no aparecio en ${MAX}s: nada que desbloquear"
    exit 1
fi

n=0
while [ "$n" -lt "$INTENTOS" ]; do
    if rfkill list bluetooth 2>/dev/null | grep -q "Soft blocked: yes"; then
        rfkill unblock bluetooth
    fi
    sleep 2
    n=$((n + 1))
    rfkill list bluetooth 2>/dev/null | grep -q "Soft blocked: yes" || break
done

if rfkill list bluetooth 2>/dev/null | grep -q "Soft blocked: yes"; then
    logger -t bt-rfkill "ERROR: hci0 sigue bloqueado tras ${INTENTOS} intentos"
    exit 1
fi

logger -t bt-rfkill "hci0 desbloqueado tras ${i}s de espera y ${n} intento(s)"
exit 0

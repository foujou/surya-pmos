#!/bin/sh
# Avisar a PipeWire de que ya hay camaras.
#
# POR QUE
#   wireplumber enumera las camaras AL ARRANCAR. Los sensores estan en lista negra
#   y se cargan despues (camss-diferido.service), asi que cuando aparecen ya es
#   tarde: `cam -l` las lista, pero la aplicacion sigue sin camara. Hay que
#   reiniciar wireplumber para que las vea.
#
#   Esto lo hacia audio-diferido.service; al desactivarlo el 2026-08-22 se perdio,
#   y la camara dejo de funcionar aunque los modulos estuvieran cargados.
#
# ⚠️⚠️ NUNCA con una llamada en curso: reiniciar wireplumber la deja sin audio.
#    Si hay llamada, no se hace nada -- ya se hara al siguiente arranque.
#
# ⚠️⚠️ ESTE REINICIO TIENE UN EFECTO COLATERAL: el backend nativo de HFP solo
#    puede tenerlo UNA instancia de wireplumber (socket RFCOMM + los UUID
#    0000111e/0000111f en BlueZ). Cada reinicio vuelve a echar esa carrera, y si
#    la gana una instancia que luego muere, NADIE sirve el HFP: el casco conecta
#    solo en A2DP y TODA llamada por casco sale MUDA el arranque entero.
#    Por eso existe hfp-registrado.service, que comprueba el pid vivo 90 s
#    despues y reinicia una vez si hace falta. Si tocas los tiempos de aqui,
#    mira aquel. Historia: bluetooth-call/HFP-REGISTRO-PERDIDO.md
set -u
sleep 5

if mmcli -m 0 --voice-list-calls 2>/dev/null | grep -q '/Call/[0-9]'; then
	echo "avisar-camaras: hay una llamada en curso, NO toco wireplumber"
	exit 0
fi

U=$(loginctl list-users --no-legend 2>/dev/null | awk '$1>=1000 {print $1; exit}')
[ -n "$U" ] || { echo "avisar-camaras: no hay sesion de usuario todavia"; exit 0; }

# Cuenta las camaras que PipeWire publica de verdad (no basta con que wireplumber
# las haya enumerado en su diario: el 2026-12-25 se midio un reinicio que las
# enumeraba sin publicar ningun nodo, y el portal seguia con IsCameraPresent=false).
contar_camaras() {
	XDG_RUNTIME_DIR=/run/user/"$U" DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/"$U"/bus \
		wpctl status 2>/dev/null | grep -c -E 'Built-in .*Camera'
}

n=$(contar_camaras)
if [ "$n" -ge 1 ]; then
	echo "avisar-camaras: las camaras ya estan publicadas ($n), nada que hacer"
	exit 0
fi

for intento in 1 2; do
	if ! systemctl --user -M "$U@" restart wireplumber 2>/dev/null; then
		echo "avisar-camaras: no se pudo reiniciar wireplumber"
		exit 0
	fi
	sleep 6
	n=$(contar_camaras)
	echo "avisar-camaras: intento $intento -> $n camara(s) publicada(s)"
	[ "$n" -ge 1 ] && exit 0
done

echo "avisar-camaras: las camaras siguen sin publicarse tras 2 intentos"
exit 1


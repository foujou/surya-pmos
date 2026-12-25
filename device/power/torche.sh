#!/bin/sh
# Torche du flash arrière — Poco X3 NFC (surya)
# Matériel : PM8150L, nœud /soc@0/spmi@c440000/pmic@5/led-controller@d300/led-1
# Pilote   : leds-qcom-flash (CONFIG_LEDS_QCOM_FLASH=y), classe LED flash
#
# Usage :
#   torche.sh on [niveau]     allume (niveau 0-255, défaut 120)
#   torche.sh off             éteint
#   torche.sh toggle [niveau] bascule
#   torche.sh etat            affiche la valeur courante
#
# Écriture : l'utilisateur du siège (règle udev 93-torche-uaccess.rules, TAG+="uaccess"),
# sinon repli sur `sudo -n`.
set -u

L=/sys/class/leds/white:flash/brightness
NIVEAU_DEFAUT=120

[ -e "$L" ] || { echo "torche: $L introuvable (leds-qcom-flash non chargé ?)"; exit 1; }

ecrire() {
	if [ -w "$L" ]; then
		printf '%s\n' "$1" > "$L" 2>/dev/null && return 0
	fi
	sudo -n sh -c "printf '%s\n' '$1' > $L" 2>/dev/null && return 0
	echo "torche: écriture refusée sur $L — lancer en root, ou depuis le siège"
	return 1
}

lire() {
	v=$(cat "$L" 2>/dev/null) || v=0
	echo "${v:-0}"
}

NIVEAU=${2:-$NIVEAU_DEFAUT}
case "$NIVEAU" in
''|*[!0-9]*) echo "torche: niveau invalide: $NIVEAU"; exit 2 ;;
esac
[ "$NIVEAU" -le 255 ] || NIVEAU=255

case "${1:-}" in
on)
	ecrire "$NIVEAU" && echo "torche allumée ($NIVEAU/255)"
	;;
off)
	ecrire 0 && echo "torche éteinte"
	;;
toggle)
	if [ "$(lire)" -gt 0 ]; then
		ecrire 0 && echo "torche éteinte"
	else
		ecrire "$NIVEAU" && echo "torche allumée ($NIVEAU/255)"
	fi
	;;
etat|status)
	echo "brightness=$(lire)"
	;;
*)
	echo "usage: $0 on|off|toggle|etat [niveau 0-255]"
	exit 2
	;;
esac

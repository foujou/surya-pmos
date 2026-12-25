#!/bin/sh
# /usr/local/sbin/camara-veille.sh
#
# Descarga la camara ANTES de la veille y la recarga al despertar.
#
# ── Por qué existe ────────────────────────────────────────────────────────────
# Mesuré sur surya le 2026-12-25 (noyau r93, caméra chargée) : a cada reprise,
# le VCM de l'autofocus parle I2C alors que le CCI (camss) n'est pas encore
# réveillé :
#
#     dw9807 12-000c: I2C write STATUS address fail ret = -110
#     dw9807_vcm_resume I2C failure: -110
#     i2c-qcom-cci ac4a000.cci: master 0 queue 0 timeout     (x4)
#
# et le cycle veille/reprise suivant se bloque À L'ENTRÉE EN VEILLE
# (« PM: suspend entry (s2idle) », journal tronqué, pstore vide, appui long sur
# Power obligatoire). Reproduit le 2026-12-25 : 2 veilles propres puis figement
# à la 3e. Le noyau n'a pas de NMI ni d'UART sur ce SoC : aucune trace
# n'est espérable, donc on supprime la condition au lieu de la diagnostiquer.
#
# Précédent dans le dépôt : le patch 0124 a déjà corrigé un bug du MÊME pilote
# dont le suspend coupait le régulateur deux fois et annulait TOUTES les
# suspensions du système (voir camss-diferido.service).
#
# ── Ce que ça coûte ──────────────────────────────────────────────────────────
# ~5 s au réveil avant que la caméra ne soit de nouveau publiée dans PipeWire.
# Une capture en cours est interrompue par la veille de toute façon.
#
# ── Vérifier ────────────────────────────────────────────────────────────────
#   cat /var/log/camara-veille.log
#   journalctl -k -b | grep -c dw9807        -> doit rester à 0 après une veille
#   wpctl status | grep -i camera            -> « Built-in Back Camera » au réveil
#
set -u
LOG=/var/log/camara-veille.log
MODS='qcom_camss|imx682|s5k3t2|dw9807_vcm'

log() { echo "$(date -u +%H:%M:%S) $*" >>"$LOG"; }
mods() { lsmod | awk -v p="^($MODS)\$" '$1 ~ p {printf "%s ", $1}'; }
uid() { loginctl list-users --no-legend 2>/dev/null | awk '$1>=1000 {print $1; exit}'; }

wp() {
    # ⚠️ NE JAMAIS appeler « systemctl --user » directement depuis root : ça
    # échoue (Operation not permitted) ET laisse le script bloqué ensuite dans
    # la commande suivante. Le seul chemin qui marche est -M <uid>@, celui
    # qu'utilise déjà avisar-camaras.sh.
    U=$(uid)
    [ -n "$U" ] || { log "  wp: pas de session utilisateur"; return 0; }
    timeout 20 systemctl --user -M "$U@" "$1" wireplumber >>"$LOG" 2>&1 \
        && log "  wp: $1 wireplumber OK" || log "  wp: $1 wireplumber ECHEC"
}

case "${1:-}" in
pre)
    log "pre: début (modules: $(mods))"
    # Si la recharge du réveil précédent tourne encore (elle démarre juste après
    # le dégel de user.slice), on l'arrête : borné, pour ne jamais retarder la
    # veille indéfiniment.
    timeout 20 systemctl stop camara-despertar.service 2>/dev/null
    # wireplumber tient /dev/media0 et les subdevs : sans l'arrêter, rmmod -> EBUSY.
    wp stop
    for m in imx682 s5k3t2 dw9807_vcm qcom_camss; do
        if rmmod "$m" 2>>"$LOG"; then log "  rmmod $m OK"; else log "  rmmod $m ECHEC"; fi
    done
    log "pre: fin (modules: $(mods))"
    ;;
post)
    log "post: début"
    # Même séquence que camss-diferido.service : camss d'abord, puis les
    # capteurs espacés (sinon les subdevs ne se créent pas : mesuré 19 -> 0).
    modprobe -q qcom_camss && log "  modprobe qcom_camss OK" || log "  modprobe qcom_camss ECHEC"
    sleep 3
    modprobe -q imx682
    sleep 1
    modprobe -q s5k3t2
    sleep 1
    modprobe -q dw9807_vcm
    # wireplumber énumère les caméras À SON DÉMARRAGE : il doit repartir APRÈS
    # les modules, sinon la caméra existe mais l'application ne la voit pas.
    wp start
    # ⚠️ Et parfois il énumère SANS publier le nœud (mesuré le 2026-12-25 au
    # réveil : `cam -l` voit les 2 capteurs, `wpctl` n'a aucune source et le
    # portail est tombé). avisar-camaras.sh est l'outil du dépôt pour ce cas
    # précis : il compte les caméras réellement publiées et relance wireplumber
    # jusqu'à 2 fois. Il refuse d'agir si un appel est en cours.
    timeout 60 /usr/local/sbin/avisar-camaras.sh >>"$LOG" 2>&1 \
        && log "  avisar-camaras OK" || log "  avisar-camaras ECHEC"
    log "post: fin videos=$(ls /dev/video* 2>/dev/null | wc -l) subdevs=$(ls /dev/v4l-subdev* 2>/dev/null | wc -l)"
    ;;
*)
    echo "usage: $0 pre|post" >&2
    exit 2
    ;;
esac
exit 0

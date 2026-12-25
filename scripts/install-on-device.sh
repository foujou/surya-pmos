#!/bin/sh
# Copy the device configuration onto a running postmarketOS install.
#
#   ./install-on-device.sh <hostname-or-ip>
#
# It only writes configuration; it never touches the kernel or the packages,
# which come from the image built with pmbootstrap.
set -eu

HOST=${1:?usage: install-on-device.sh <hostname-or-ip>}
HERE=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)

say() { printf '\n== %s\n' "$*"; }

# VoiceCall.conf uses controls that only exist from kernel r93 ('Voice Tx Capture Switch',
# 'Voice Calibration'). With an older kernel the call profile does not load and calls lose audio.
REL=$(ssh "$HOST" uname -r)
R=${REL##*.r}
case "$R" in ''|*[!0-9]*) echo "cannot read the kernel release ($REL)"; exit 1 ;; esac
[ "$R" -ge 93 ] || { echo "kernel $REL: this configuration needs r93 or later (kernel/)"; exit 1; }

# Prérequis : /usr/bin/stdbuf, utilisé par hexagonrpcd-adsp-audiopd.service et par l'override de
# hexagonrpcd-adsp-rootpd.service. BusyBox n'a pas d'applet stdbuf : sans coreutils, les deux
# services échouent en 203/EXEC (audiopd jamais actif, alors que le reste semble en place).
ssh "$HOST" 'command -v stdbuf >/dev/null 2>&1' || \
  echo "AVERTISSEMENT : stdbuf absent sur $HOST -> 'apk add coreutils', sinon audiopd et rootpd échouent en 203/EXEC"

say "ALSA UCM (audio routing and call volume)"
ssh "$HOST" 'sudo mkdir -p /usr/share/alsa/ucm2/conf.d/sm8250'
scp -q "$HERE"/device/audio/*.conf "$HOST":/tmp/
ssh "$HOST" 'sudo mv /tmp/POCO-X3.conf /tmp/HiFi.conf /tmp/VoiceCall.conf \
                     /usr/share/alsa/ucm2/conf.d/sm8250/'

say "wireplumber (Bluetooth calls)"
ssh "$HOST" 'mkdir -p ~/.config/wireplumber/wireplumber.conf.d \
                      ~/.local/share/wireplumber/scripts/device \
                      ~/.local/share/wireplumber/scripts/node'
scp -q "$HERE"/device/wireplumber/*.conf "$HOST":'~/.config/wireplumber/wireplumber.conf.d/'
# The Lua files MUST go here: anywhere else and wireplumber refuses to start.
scp -q "$HERE"/device/wireplumber/*.lua "$HOST":'~/.local/share/wireplumber/scripts/device/'
scp -q "$HERE"/device/wireplumber/node/*.lua "$HOST":'~/.local/share/wireplumber/scripts/node/'

say "kernel module options (SLIMbus channel removal, voice session)"
# slimbus.conf turns on patch 0130: without it, moving a call from the speaker back to a
# Bluetooth headset leaves it mute both ways. The SLIMbus controller is loaded by
# armar-audio-sistema.sh with `modprobe --ignore-install`, which does read `options`.
scp -q "$HERE"/device/modprobe/*.conf "$HOST":/tmp/
ssh "$HOST" 'sudo install -m644 /tmp/slimbus.conf /tmp/q6voice.conf /etc/modprobe.d/
             P=/sys/module/slim_qcom_ngd_ctrl/parameters/remove_channels
             [ -f $P ] && echo Y | sudo tee $P >/dev/null || true'

say "power (deferred module loading, UFS, sysctl, camera after boot)"
# ⚠️ Ce bloc manquait, et son absence a coûté une soirée entière le 2026-12-24.
# Sans 99-carga-diferida.conf, udev autocharge au coldplug qcom_camss, imx682,
# s5k3t2 et snd_soc_sm8250. Mesuré : « i2c-qcom-cci ... timeout » à 35 s, puis
# « sensor_process crash: SNS_REG_INIT » 2 s plus tard, l'ADSP tombe (3 fois par
# boot) et l'audio avec lui. Et snd_soc_sm8250 autochargé est la course qui fige
# pendant « Coldplug All udev Devices » — l'endroit exact où le journal s'arrêtait.
scp -q "$HERE"/device/power/99-carga-diferida.conf \
       "$HERE"/device/power/90-cuelgues.conf \
       "$HERE"/device/power/99-ufs-sin-escalado.rules \
       "$HERE"/device/power/90-usb-runtime-pm.rules \
       "$HERE"/device/power/91-bt-uart-sin-despertar.rules \
       "$HERE"/device/power/92-bt-rfkill-desbloqueo.rules \
       "$HERE"/device/power/93-torche-uaccess.rules \
       "$HERE"/device/power/torche.sh \
       "$HERE"/device/power/50-sensores-adsp \
       "$HERE"/device/power/perro-vivo.sh \
       "$HERE"/device/power/perro-vivo.service \
       "$HERE"/device/power/avisar-camaras.sh \
       "$HERE"/device/power/52-camara-frontal-oculta.conf \
       "$HERE"/device/power/camss-diferido.service \
       "$HERE"/device/power/bt-rfkill-desbloqueo.sh \
       "$HERE"/device/power/bt-rfkill-desbloqueo.service \
       "$HERE"/device/power/60-cpuidle-wfi \
       "$HERE"/device/power/camara-veille.sh \
       "$HERE"/device/power/camara-veille.service \
       "$HERE"/device/power/camara-despertar.service \
       "$HERE"/device/power/55-camara-despertar \
       "$HOST":/tmp/
ssh "$HOST" 'set -e
  sudo install -m644 /tmp/99-carga-diferida.conf /etc/modprobe.d/
  sudo install -m644 /tmp/90-cuelgues.conf /etc/sysctl.d/
  sudo sysctl -p /etc/sysctl.d/90-cuelgues.conf >/dev/null
  sudo install -m644 /tmp/99-ufs-sin-escalado.rules /tmp/90-usb-runtime-pm.rules \
                  /tmp/91-bt-uart-sin-despertar.rules /etc/udev/rules.d/
  # 92-bt-rfkill-desbloqueo : lance bt-rfkill-desbloqueo.service en el evento "add"
  # de hci0 (sin el, le BT arrive « Soft blocked: yes » à chaque démarrage).
  sudo install -m644 /tmp/92-bt-rfkill-desbloqueo.rules /etc/udev/rules.d/
  # 93-torche-uaccess : ACL de siège sur /sys/class/leds/white:flash/brightness,
  # pour allumer la torche sans sudo (mesuré le 2026-12-25 : ACL_OK).
  sudo install -m644 /tmp/93-torche-uaccess.rules /etc/udev/rules.d/
  sudo udevadm control --reload
  # 50-sensores-adsp : relance les capteurs de l ADSP au réveil (systemd arrête
  # la unité avant de suspendre, et personne ne la redémarre).
  sudo install -m755 /tmp/50-sensores-adsp /usr/lib/systemd/system-sleep/50-sensores-adsp
  # 60-cpuidle-wfi : sans lui, la veille ne se réveille JAMAIS sur ce noyau
  # (rail CPU coupé, aucun réveil routé faute de PDC dans le DT).
  # ⚠️ OBLIGATOIREMENT dans /usr/lib/systemd/system-sleep/ : systemd 262
  # (262.2 sur cette image) ne lit QUE ce répertoire — un hook posé dans
  # /etc/systemd/system-sleep/ est ignoré EN SILENCE (vérifié : le binaire ne
  # contient que la chaîne « /usr/lib/systemd/system-sleep »). Mesuré le
  # 2026-12-25 : avec le hook dans /etc, la vraie veille ne se réveillait
  # jamais ; dans /usr/lib, deux veilles réelles de 35 s réveillées par le RTC,
  # suspend_stats success=1, aucun crash ADSP, carte son intacte.
  sudo install -m755 /tmp/60-cpuidle-wfi /usr/lib/systemd/system-sleep/60-cpuidle-wfi
  # Un hook resté dans /etc ne sert à rien : on nettoie une éventuelle copie.
  sudo rm -f /etc/systemd/system-sleep/60-cpuidle-wfi
  sudo install -Dm755 /tmp/perro-vivo.sh /usr/local/sbin/perro-vivo.sh
  sudo install -Dm755 /tmp/avisar-camaras.sh /usr/local/sbin/avisar-camaras.sh
  sudo install -Dm755 /tmp/torche.sh /usr/local/sbin/torche.sh
  # 52-camara-frontal-oculta : la caméra AVANT (s5k3t2) ne peut pas allouer de
  # tampons (« Unable to create buffer » sur camera@10, mesuré le 2026-12-25) ;
  # Snapshot 51 l ouvre pourtant par défaut → écran noir. On ne publie pas son
  # nœud dans PipeWire. Le MODULE reste chargé : sans s5k3t2 le graphe média de
  # camss ne se ferme pas et il n y a plus AUCUNE caméra (« No sensor found »).
  sudo install -Dm644 /tmp/52-camara-frontal-oculta.conf \
       /etc/wireplumber/wireplumber.conf.d/52-camara-frontal-oculta.conf
  sudo install -Dm755 /tmp/bt-rfkill-desbloqueo.sh /usr/local/sbin/bt-rfkill-desbloqueo.sh
  sudo install -m644 /tmp/perro-vivo.service /tmp/camss-diferido.service \
                  /tmp/bt-rfkill-desbloqueo.service /etc/systemd/system/
  sudo systemctl daemon-reload
  # camss-diferido : ACTIVÉ depuis le 2026-12-25 16h21, et vérifié par un vrai
  # reboot (modules chargés, 10/10 votes synchronisés, portail caméra « true »,
  # aucune caméra avant publiée, Snapshot opérationnel).
  # ⚠️ Historique : avec le noyau r93 de pmOS, un chargement PRÉCOCE (udev,
  # coldplug) cassait tout — « i2c-qcom-cci timeout » en rafale → panique
  # (panic_on_oops) → redémarrage. Le chargement DIFFÉRÉ (10 s après
  # multi-user) ne pose pas ce problème : mesuré sur deux boots frais puis
  # sur un reboot complet, sans un seul figement.
  sudo systemctl enable camss-diferido.service
  # camara-veille : décharge la caméra AVANT la veille et la recharge au réveil
  # (hook 55-camara-despertar). Sans elle, chaque reprise logue
  # « dw9807_vcm_resume I2C failure: -110 » et le cycle suivant se bloque à
  # l entrée en veille — mesuré le 2026-12-25 : figement à la 3e veille, puis
  # 6 veilles propres avec ce correctif. Détail dans device/power/camara-veille.sh.
  sudo install -Dm755 /tmp/camara-veille.sh /usr/local/sbin/camara-veille.sh
  # ⚠️ /usr/lib/systemd/system-sleep/ et pas /etc/... : systemd 262 ne lit que le premier.
  sudo install -m755 /tmp/55-camara-despertar /usr/lib/systemd/system-sleep/55-camara-despertar
  sudo install -m644 /tmp/camara-veille.service /etc/systemd/system/
  sudo install -m644 /tmp/camara-despertar.service /etc/systemd/system/
  sudo systemctl daemon-reload
  sudo systemctl enable camara-veille.service
  # perro-vivo (chien de garde matériel) : installé mais LAISSÉ DÉSACTIVÉ.
  # Un faux positif redémarre le téléphone ; à n activer qu une fois l image
  # stabilisée : sudo systemctl enable perro-vivo.service
  sudo systemctl disable perro-vivo.service 2>/dev/null || true
  # bt-rfkill-desbloqueo : PAS de `systemctl enable` (l unité n a pas de [Install]).
  # Elle est lancée par la règle udev 92-bt-rfkill-desbloqueo.rules sur l événement
  # « add » de hci0. Un `enable` avec WantedBy=multi-user.target provoque un abrazo
  # mortal avec armar-audio.service (mesuré le 2026-12-24 à 22h33) : plus de son,
  # plus de Bluetooth. On s assure seulement qu aucun lien périmé ne subsiste.
  sudo systemctl disable bt-rfkill-desbloqueo.service 2>/dev/null || true'

say "notifications (sound and vibration)"
# feedbackd n est PAS dans l image preconstruite : sans lui, aucun retour haptique
# (mesure le 2026-12-24 : le moteur aw8695 repond a fftest, mais rien ne le pilote).
# Il s active par D-Bus, il n y a pas d unite systemd a activer.
#   feedbackd-udev    -> 72-feedbackd.rules (tag FEEDBACKD_TYPE=vibra + uaccess)
#   feedbackd-systemd -> seulement fbd-alert-slider, inutile ici
ssh "$HOST" 'sudo apk add --no-progress feedbackd feedbackd-udev'
scp -q "$HERE"/device/notifications/73-surya-vibra.rules "$HOST":/tmp/
scp -q "$HERE"/device/notifications/'xiaomi,surya.json' "$HOST":/tmp/
ssh "$HOST" 'sudo install -Dm644 /tmp/73-surya-vibra.rules /etc/udev/rules.d/73-surya-vibra.rules
             # /usr/local, not /usr/share: a package upgrade would wipe the latter
             sudo install -Dm644 /tmp/"xiaomi,surya.json" \
                  /usr/local/share/feedbackd/themes/"xiaomi,surya.json"
             sudo udevadm control --reload-rules && sudo udevadm trigger -s input
             pkill -x feedbackd || true'

say "pstore writable by the user (so the warning survives a reboot)"
# /dev/pmsg0 is pstore's userspace channel: what is written there reappears in
# /var/lib/systemd/pstore/pmsg-ramoops-0 after a reboot. It ships root:root, so a
# user service cannot leave a trace that outlives a crash -- which is exactly when
# it matters. aviso-bt-caido needs it.
scp -q "$HERE"/device/power/99-pmsg-escribible.rules "$HOST":/tmp/
ssh "$HOST" 'sudo install -Dm644 /tmp/99-pmsg-escribible.rules /etc/udev/rules.d/99-pmsg-escribible.rules
             sudo udevadm control --reload && sudo udevadm trigger --name-match=pmsg0'

say "services"
scp -q "$HERE"/device/services/* "$HOST":/tmp/
ssh "$HOST" 'set -e
  mkdir -p ~/.local/bin ~/.config/systemd/user
  # the headset call supervisor (needs py3-gobject3); its unit keeps the old name
  install -m755 /tmp/armar-audio-usuario.sh /tmp/supervisor-llamada-bt.py ~/.local/bin/
  install -m644 /tmp/armar-audio-usuario.service /tmp/llamada-al-bluetooth.service \
                /tmp/hfp-registrado.service /tmp/aviso-bt-caido.service \
                ~/.config/systemd/user/
  # ⚠️ Chaque unité a SON chemin : les vérifier une par une. Un décalage bin/sbin donne
  # un 203/EXEC silencieux au démarrage (mesuré le 2026-12-24 : hfp-registrado et
  # aviso-bt-caido redémarraient en boucle toutes les 30 s, scripts installés dans
  # /usr/local/sbin alors que les unités appellent /usr/local/bin).
  #   armar-audio.service           → /usr/local/sbin/armar-audio-sistema.sh
  #   hfp-registrado.service (user) → /usr/local/bin/hfp-registrado.sh
  #   aviso-bt-caido.service (user) → /usr/local/bin/aviso-bt-caido.sh
  # -D crée les parents, absents sur une installation pmOS neuve.
  sudo install -Dm755 /tmp/armar-audio-sistema.sh /usr/local/sbin/armar-audio-sistema.sh
  sudo install -Dm755 /tmp/hfp-registrado.sh      /usr/local/bin/hfp-registrado.sh
  sudo install -Dm755 /tmp/aviso-bt-caido.sh      /usr/local/bin/aviso-bt-caido.sh
  sudo install -m644 /tmp/armar-audio.service /tmp/gnss-engine-unlock.service \
                     /etc/systemd/system/
  systemctl --user daemon-reload
  # ⚠️ goa-keyring-fix N EST PAS installée ni activée : son unité appelle
  # /usr/local/bin/goa-keyring-fix.sh, qui n existe pas dans le dépôt. L activer ne
  # pouvait que produire un 203/EXEC à chaque session graphique.
  systemctl --user enable armar-audio-usuario llamada-al-bluetooth hfp-registrado \
                          aviso-bt-caido
  sudo systemctl daemon-reload
  sudo systemctl enable armar-audio gnss-engine-unlock'

say "echo cancellation (needs hexagonrpcd from packages/hexagonrpcd)"
# The canceller is a dynamic module the ADSP's audio PD loads over fastrpc, so that PD has to be
# served. The boot service turns cancellation on only if the factory voice calibration is in
# /lib/firmware (not included, see docs/echo-cancellation.es.md); otherwise calls stay in
# passthrough and work as before.
scp -q "$HERE"/device/echo/* "$HOST":/tmp/
ssh "$HOST" 'set -e
  sudo mkdir -p /etc/systemd/system/hexagonrpcd-adsp-rootpd.service.d
  sudo install -m644 /tmp/hexagonrpcd-adsp-rootpd.override-fwdir.conf \
                     /etc/systemd/system/hexagonrpcd-adsp-rootpd.service.d/override-fwdir.conf
  sudo install -m644 /tmp/hexagonrpcd-adsp-audiopd.service /tmp/cancelacion-eco.service \
                     /etc/systemd/system/
  # /usr/local/sbin n existe pas sur une installation pmOS neuve, et le BusyBox install ne cree
  # pas le dossier cible (echec : can not create /usr/local/sbin/ - is a directory), ce qui
  # laissait audiopd installe mais NON active. D ou -D, qui cree les parents.
  sudo install -Dm755 /tmp/activar-cancelacion-eco.sh /usr/local/sbin/activar-cancelacion-eco.sh
  sudo systemctl daemon-reload
  sudo systemctl enable hexagonrpcd-adsp-audiopd.service
  # pulled in by armar-audio.service; reenable drops any old multi-user.target link (a cycle)
  sudo systemctl reenable cancelacion-eco.service'

say "Done. Reboot the phone so everything comes up in the right order."

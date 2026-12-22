{
  flake.homeModules.midi =
    { pkgs, lib, ... }:
    let
      pathDeps = with pkgs; [
        alsa-utils
        coreutils
        findutils
        fluidsynth
        gawk
        gnugrep
        gnused
        pipewire
        pulseaudioFull
        python3
        systemd
      ];

      binPath = lib.makeBinPath pathDeps;

      pianoSoundfontDir = "${pkgs.soundfont-ydp-grand}/share/soundfonts";
      gmSoundfontDir = "${pkgs.soundfont-fluid}/share/soundfonts";
      arachnoSoundfontDir = "${pkgs.soundfont-arachno}/share/soundfonts";
      generaluserSoundfontDir = "${pkgs.soundfont-generaluser-gs}/share/soundfonts";
      portFileExpr = "\${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/midi-shell.port";

      midiConnect = pkgs.writeShellScriptBin "midi-connect" ''
        export PATH="${binPath}:$PATH"

        target_client="$(aconnect -o | awk -F"'" '/client [0-9]+:/ && /MidiSynth/ { gsub(/^client |:.*$/, "", $1); print $1; exit }')"
        if [ -z "$target_client" ]; then
          if [ "''${1:-}" != "--quiet" ]; then
            echo "MidiSynth ALSA sequencer port not found (is midi-synth running?)." >&2
          fi
          exit 1
        fi

        already_connected="$(aconnect -l | awk -v target="$target_client:0" '
          /^client [0-9]+:/ { cid=$2; sub(/:/, "", cid) }
          /^[[:space:]]+[0-9]+ / { pid=$1 }
          /Connecting To:/ && index($0, target) { print cid ":" pid }
        ')"

        connected=0
        while IFS= read -r line; do
          client_id="$(printf '%s\n' "$line" | awk -F':' '{ gsub(/^client /, "", $1); print $1 }')"
          if [ -n "$client_id" ]; then
            if printf '%s\n' "$already_connected" | grep -qx "$client_id:0"; then
              continue
            fi
            if aconnect "$client_id:0" "$target_client:0" 2>/dev/null; then
              connected=$((connected + 1))
              echo "Connected $line ($client_id:0) -> MidiSynth ($target_client:0)"
            fi
          fi
        done < <(
          aconnect -i | awk '
            /^client [0-9]+:/ {
              if ($0 !~ /Midi Through/ && $0 !~ /MidiSynth/ && $0 !~ /PipeWire/ && $0 !~ /System/) {
                print
              }
            }
          '
        )

        if [ "''${1:-}" != "--quiet" ] && [ "$connected" -eq 0 ]; then
          echo "No new external MIDI inputs connected (MidiSynth is $target_client:0)."
        fi
      '';

      midiWatchRunner = pkgs.writeShellScript "midi-watch-runner" ''
        set -euo pipefail
        export PATH="${binPath}:$PATH"

        list_keyboards() {
          aconnect -i 2>/dev/null | awk '
            /^client [0-9]+:/ {
              if ($0 !~ /Midi Through/ && $0 !~ /MidiSynth/ && $0 !~ /PipeWire/ && $0 !~ /System/) {
                print
              }
            }
          ' | sort || true
        }

        prev="$(list_keyboards)"

        while true; do
          sleep 2
          curr="$(list_keyboards)"
          if [ "$curr" != "$prev" ]; then
            if [ -n "$curr" ]; then
              # Check if any new keyboard line appeared compared to prev
              added="$(comm -13 <(printf '%s\n' "$prev") <(printf '%s\n' "$curr") | sed '/^$/d')"
              if [ -n "$added" ] && systemctl --user is-active --quiet midi-synth.service; then
                echo "New MIDI device detected:"
                printf '%s\n' "$added"
                sleep 0.5
                was_local=0; was_mic=0
                systemctl --user is-active --quiet midi-local.service && was_local=1
                systemctl --user is-active --quiet midi-mic.service && was_mic=1
                echo "Restarting midi-synth (local=$was_local, mic=$was_mic)..."
                systemctl --user restart midi-synth.service
                for _ in 1 2 3 4 5 6 7 8 9 10; do
                  if pactl list short sinks 2>/dev/null | grep -q 'midi_synth_out'; then
                    break
                  fi
                  sleep 0.2
                done
                if [ "$was_local" -eq 1 ]; then
                  systemctl --user start midi-local.service
                fi
                if [ "$was_mic" -eq 1 ]; then
                  systemctl --user start midi-mic.service
                fi
              fi
            fi
            prev="$curr"
          fi
        done
      '';

      midiSynthRunner = pkgs.writeShellScript "midi-synth-runner" ''
        set -euo pipefail
        export PATH="${binPath}:$PATH"

        state_dir="''${XDG_STATE_HOME:-$HOME/.local/state}/midi"
        port_file="${portFileExpr}"
        mkdir -p "$state_dir"

        shell_port="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1]); s.close()')"
        printf '%s\n' "$shell_port" > "$port_file"

        sf_choice="''${MIDI_SOUNDFONT:-}"
        if [ -z "$sf_choice" ] && [ -f "$state_dir/soundfont" ]; then
          sf_choice="$(cat "$state_dir/soundfont")"
        fi

        gain="0.8"
        if [ -f "$state_dir/gain" ]; then
          saved_gain="$(cat "$state_dir/gain")"
          if [ -n "$saved_gain" ]; then
            gain="$saved_gain"
          fi
        fi

        preset=""
        if [ -f "$state_dir/preset" ]; then
          preset="$(cat "$state_dir/preset")"
        fi

        reverb_active="true"
        if [ -f "$state_dir/reverb_active" ]; then
          saved_val="$(cat "$state_dir/reverb_active")"
          [ -n "$saved_val" ] && reverb_active="$saved_val"
        fi

        reverb_room="0.5"
        if [ -f "$state_dir/reverb_room" ]; then
          saved_val="$(cat "$state_dir/reverb_room")"
          [ -n "$saved_val" ] && reverb_room="$saved_val"
        fi

        reverb_damp="0.3"
        if [ -f "$state_dir/reverb_damp" ]; then
          saved_val="$(cat "$state_dir/reverb_damp")"
          [ -n "$saved_val" ] && reverb_damp="$saved_val"
        fi

        reverb_width="0.8"
        if [ -f "$state_dir/reverb_width" ]; then
          saved_val="$(cat "$state_dir/reverb_width")"
          [ -n "$saved_val" ] && reverb_width="$saved_val"
        fi

        reverb_level="0.7"
        if [ -f "$state_dir/reverb_level" ]; then
          saved_val="$(cat "$state_dir/reverb_level")"
          [ -n "$saved_val" ] && reverb_level="$saved_val"
        fi

        reverb_send=""
        if [ -f "$state_dir/reverb_send" ]; then
          reverb_send="$(cat "$state_dir/reverb_send")"
        fi

        case "$sf_choice" in
          ""|piano|ydp|ydp-grand)
            soundfont="$(find "${pianoSoundfontDir}" -maxdepth 1 -type f -name '*.sf2' | sort | head -n 1)"
            ;;
          gm|fluid)
            soundfont="$(find "${gmSoundfontDir}" -maxdepth 1 -type f -name '*.sf2' | sort | head -n 1)"
            ;;
          arachno)
            soundfont="$(find "${arachnoSoundfontDir}" -maxdepth 1 -type f -name '*.sf2' | sort | head -n 1)"
            ;;
          generaluser|generaluser-gs|gu)
            soundfont="$(find "${generaluserSoundfontDir}" -maxdepth 1 -type f -name '*.sf2' | sort | head -n 1)"
            ;;
          *)
            soundfont="$sf_choice"
            ;;
        esac

        if [ -z "$soundfont" ] || [ ! -f "$soundfont" ]; then
          echo "Error: SoundFont not found: '$soundfont'" >&2
          exit 1
        fi

        # Clean up any leftover null sink with the same name
        existing_mod="$(pactl list short modules | awk '/module-null-sink/ && /sink_name=midi_synth_out/ { print $1; exit }')"
        if [ -n "$existing_mod" ]; then
          pactl unload-module "$existing_mod" 2>/dev/null || true
        fi

        sink_mod="$(pactl load-module module-null-sink \
          sink_name=midi_synth_out \
          sink_properties=device.description=MIDI_Synth_Internal)"

        watcher_pid=""
        restore_pid=""
        synth_pid=""

        cleanup() {
          if [ -n "$watcher_pid" ]; then
            kill "$watcher_pid" 2>/dev/null || true
          fi
          if [ -n "$restore_pid" ]; then
            kill "$restore_pid" 2>/dev/null || true
          fi
          if [ -n "$synth_pid" ]; then
            kill "$synth_pid" 2>/dev/null || true
          fi
          if [ -n "$sink_mod" ]; then
            pactl unload-module "$sink_mod" 2>/dev/null || true
          fi
          rm -f "$port_file"
        }
        trap cleanup EXIT INT TERM

        (
          # Wait briefly for FluidSynth to register its ALSA sequencer port
          sleep 0.5
          while true; do
            ${midiConnect}/bin/midi-connect --quiet || true
            sleep 1
          done
        ) &
        watcher_pid=$!

        if [ -n "$preset" ] || [ -n "$reverb_send" ]; then
          (
            python3 - "$shell_port" "$preset" "$reverb_send" <<'PY'
import socket, sys, time
port, prog, send = int(sys.argv[1]), sys.argv[2], sys.argv[3]
cmds = []
if prog:
    cmds.append(f"prog 0 {prog}")
if send:
    cmds.append(f"cc 0 91 {send}")
cmds.append("quit")
payload = ("\n".join(cmds) + "\n").encode()
for _ in range(25):
    try:
        with socket.create_connection(("127.0.0.1", port), 1) as s:
            s.sendall(payload)
            s.recv(4096)
        break
    except OSError:
        time.sleep(0.2)
PY
          ) &
          restore_pid=$!
        fi

        echo "Starting FluidSynth with SoundFont: $soundfont (gain: $gain, reverb: $reverb_active''${preset:+, preset: $preset})"

        PULSE_SINK=midi_synth_out fluidsynth \
          -s -i -g "$gain" -r 48000 \
          -o shell.port="$shell_port" \
          -o synth.reverb.active="$reverb_active" \
          -o synth.reverb.room-size="$reverb_room" \
          -o synth.reverb.damp="$reverb_damp" \
          -o synth.reverb.width="$reverb_width" \
          -o synth.reverb.level="$reverb_level" \
          -a pulseaudio -o audio.pulseaudio.device=midi_synth_out \
          -m alsa_seq -o midi.alsa_seq.id=MidiSynth \
          "$soundfont" &
        synth_pid=$!

        wait "$synth_pid"
      '';

      midiLocalRunner = pkgs.writeShellScript "midi-local-runner" ''
        set -euo pipefail
        export PATH="${binPath}:$PATH"

        current_sink=""

        unlink_sink() {
          local sink="$1"
          if [ -n "$sink" ]; then
            pw-link -d FluidSynth:output_FL "$sink:playback_FL" 2>/dev/null || true
            pw-link -d FluidSynth:output_FR "$sink:playback_FR" 2>/dev/null || true
          fi
        }

        cleanup() {
          unlink_sink "$current_sink"
        }
        trap cleanup EXIT INT TERM

        while true; do
          target_sink="$(pactl get-default-sink 2>/dev/null || true)"
          if [ -n "$target_sink" ] && [ "$target_sink" != "midi_synth_out" ] && [ "$target_sink" != "midi_mic_mix" ]; then
            if [ "$target_sink" != "$current_sink" ]; then
              unlink_sink "$current_sink"
              current_sink="$target_sink"
            fi
            pw-link FluidSynth:output_FL "$current_sink:playback_FL" 2>/dev/null || true
            pw-link FluidSynth:output_FR "$current_sink:playback_FR" 2>/dev/null || true
          fi
          sleep 2
        done
      '';

      midiMicRunner = pkgs.writeShellScript "midi-mic-runner" ''
        set -euo pipefail
        export PATH="${binPath}:$PATH"

        # Resolve a real physical microphone so we never create a feedback loop
        real_mic="$(pactl get-default-source 2>/dev/null || true)"
        case "$real_mic" in
          ""|midi_virtual_mic|*.monitor)
            real_mic="$(pactl list short sources | awk '$2 != "midi_virtual_mic" && $2 !~ /\.monitor$/ { print $2; exit }')"
            ;;
        esac

        if [ -z "$real_mic" ]; then
          echo "Error: Could not find a physical microphone source to merge." >&2
          exit 1
        fi

        # Clean up any leftover modules from a previous run
        for mod_id in $(pactl list short modules | awk '/sink_name=midi_mic_mix|source_name=midi_virtual_mic/ { print $1 }'); do
          pactl unload-module "$mod_id" 2>/dev/null || true
        done

        mix_mod="$(pactl load-module module-null-sink \
          sink_name=midi_mic_mix \
          sink_properties=device.description=MIDI_Mic_Mix_Internal)"

        src_mod="$(pactl load-module module-remap-source \
          master=midi_mic_mix.monitor \
          source_name=midi_virtual_mic \
          source_properties=device.description=MIDI_+_Mic)"

        cleanup() {
          pw-link -d FluidSynth:output_FL midi_mic_mix:playback_FL 2>/dev/null || true
          pw-link -d FluidSynth:output_FR midi_mic_mix:playback_FR 2>/dev/null || true
          pw-link -d "$real_mic:capture_FL" midi_mic_mix:playback_FL 2>/dev/null || true
          pw-link -d "$real_mic:capture_FR" midi_mic_mix:playback_FR 2>/dev/null || true
          if [ -n "$src_mod" ]; then
            pactl unload-module "$src_mod" 2>/dev/null || true
          fi
          if [ -n "$mix_mod" ]; then
            pactl unload-module "$mix_mod" 2>/dev/null || true
          fi
        }
        trap cleanup EXIT INT TERM

        echo "Merging physical mic '$real_mic' + MIDI synth into virtual mic 'MIDI + Mic' (midi_virtual_mic)."

        while true; do
          pw-link FluidSynth:output_FL midi_mic_mix:playback_FL 2>/dev/null || true
          pw-link FluidSynth:output_FR midi_mic_mix:playback_FR 2>/dev/null || true
          pw-link "$real_mic:capture_FL" midi_mic_mix:playback_FL 2>/dev/null || true
          pw-link "$real_mic:capture_FR" midi_mic_mix:playback_FR 2>/dev/null || true
          sleep 2
        done
      '';

      midiCli = pkgs.writeShellScriptBin "midi" ''
        set -euo pipefail
        export PATH="${binPath}:$PATH"

        state_dir="''${XDG_STATE_HOME:-$HOME/.local/state}/midi"

        save_state() {
          mkdir -p "$state_dir"
          printf '%s\n' "$2" > "$state_dir/$1"
        }

        read_state() {
          local default="''${2:-}"
          if [ -f "$state_dir/$1" ]; then
            cat "$state_dir/$1"
          else
            printf '%s\n' "$default"
          fi
        }

        is_active() {
          systemctl --user is-active --quiet "$1"
        }

        ensure_synth() {
          if ! is_active midi-synth.service; then
            systemctl --user start midi-synth.service
            # Wait briefly for null sink to come up
            for _ in 1 2 3 4 5 6 7 8 9 10; do
              if pactl list short sinks | grep -q 'midi_synth_out'; then
                break
              fi
              sleep 0.2
            done
          fi
        }

        maybe_stop_synth() {
          if ! is_active midi-local.service && ! is_active midi-mic.service; then
            systemctl --user stop midi-synth.service 2>/dev/null || true
          fi
        }

        set_feature() {
          local feature="$1"
          local unit="midi-$feature.service"
          local action="''${2:-toggle}"

          case "$action" in
            on)
              ensure_synth
              systemctl --user start "$unit"
              save_state "$feature" "on"
              echo "MIDI $feature: ON"
              ;;
            off)
              systemctl --user stop "$unit" 2>/dev/null || true
              maybe_stop_synth
              save_state "$feature" "off"
              echo "MIDI $feature: OFF"
              ;;
            toggle)
              if is_active "$unit"; then
                set_feature "$feature" off
              else
                set_feature "$feature" on
              fi
              ;;
            status)
              if is_active "$unit"; then
                echo "MIDI $feature: ON"
                exit 0
              else
                echo "MIDI $feature: OFF"
                exit 1
              fi
              ;;
            *)
              echo "Usage: midi $feature [on|off|toggle|status]" >&2
              exit 2
              ;;
          esac
        }

        show_status() {
          local synth="OFF" local_s="OFF" mic_s="OFF"
          local sf_name gain_val preset_val
          local rev_active rev_room rev_level rev_send
          sf_name="$(read_state soundfont piano)"
          gain_val="$(read_state gain 0.8)"
          preset_val="$(read_state preset 0)"
          rev_active="$(read_state reverb_active true)"
          rev_room="$(read_state reverb_room 0.5)"
          rev_level="$(read_state reverb_level 0.7)"
          rev_send="$(read_state reverb_send default)"
          is_active midi-synth.service && synth="ON"
          is_active midi-local.service && local_s="ON"
          is_active midi-mic.service && mic_s="ON"

          echo "MIDI Synth : $synth (soundfont: $sf_name, gain: $gain_val, preset: $preset_val)"
          echo "Reverb     : $rev_active (room: $rev_room, level: $rev_level, send: $rev_send)"
          echo "Local Play : $local_s"
          echo "Virtual Mic: $mic_s (Discord input: \"MIDI + Mic\")"
          echo ""
          echo "Detected ALSA MIDI devices:"
          aconnect -i | awk '
            /^client [0-9]+:/ {
              if ($0 !~ /Midi Through/ && $0 !~ /MidiSynth/ && $0 !~ /PipeWire/ && $0 !~ /System/) {
                print "  " $0
                found = 1
              }
            }
            END {
              if (!found) print "  (none currently connected)"
            }
          '
        }

        fs_cmd() {
          local port_file="${portFileExpr}"
          if ! is_active midi-synth.service; then
            echo "midi-synth is not running (start with 'midi local on' or 'midi mic on')." >&2
            exit 1
          fi
          if [ ! -f "$port_file" ]; then
            echo "midi-synth shell port file not found ($port_file)." >&2
            exit 1
          fi
          local port
          port="$(cat "$port_file")"
          python3 - "$port" "$1" <<'PY'
import socket, sys
port, cmd = int(sys.argv[1]), sys.argv[2]
with socket.create_connection(("127.0.0.1", port), 2) as s:
    s.sendall((cmd + "\nquit\n").encode())
    chunks = []
    while True:
        data = s.recv(65536)
        if not data:
            break
        chunks.append(data)
lines = b"".join(chunks).decode(errors="replace").splitlines()
for line in lines:
    if line.strip() != "cheers!":
        print(line)
PY
        }

        cmd="''${1:-status}"
        arg="''${2:-}"
        arg3="''${3:-}"

        case "$cmd" in
          local)
            set_feature local "''${arg:-toggle}"
            ;;
          mic)
            set_feature mic "''${arg:-toggle}"
            ;;
          both)
            case "''${arg:-on}" in
              on)
                ensure_synth
                systemctl --user start midi-local.service midi-mic.service
                save_state local "on"
                save_state mic "on"
                echo "MIDI local: ON"
                echo "MIDI mic  : ON"
                ;;
              off)
                systemctl --user stop midi-local.service midi-mic.service midi-synth.service 2>/dev/null || true
                save_state local "off"
                save_state mic "off"
                echo "MIDI local: OFF"
                echo "MIDI mic  : OFF"
                echo "MIDI synth: OFF (keyboard released for midiano.com / other apps)"
                ;;
              *)
                echo "Usage: midi both [on|off]" >&2
                exit 2
                ;;
            esac
            ;;
          restore)
            local_want="$(read_state local off)"
            mic_want="$(read_state mic off)"
            if [ "$local_want" = "on" ] || [ "$mic_want" = "on" ]; then
              ensure_synth
              if [ "$local_want" = "on" ]; then
                systemctl --user start midi-local.service
              fi
              if [ "$mic_want" = "on" ]; then
                systemctl --user start midi-mic.service
              fi
            fi
            ;;
          on)
            exec "$0" both on
            ;;
          off)
            exec "$0" both off
            ;;
          preset|inst)
            if [ -z "$arg" ] || [ "$arg" = "list" ]; then
              fs_cmd "inst 1"
            elif [[ "$arg" =~ ^[0-9]+$ ]]; then
              save_state preset "$arg"
              fs_cmd "prog 0 $arg"
              echo "Switched channel 0 to preset $arg:"
              fs_cmd "channels" | grep '^chan 0,' || true
            else
              match="$(fs_cmd "inst 1" | grep -i "$arg" | head -n 1 || true)"
              if [ -z "$match" ]; then
                echo "No preset matching '$arg'. Try 'midi preset list'." >&2
                exit 1
              fi
              prog_num="$(printf '%s\n' "$match" | awk -F'[- ]' '{ print $2 + 0 }')"
              save_state preset "$prog_num"
              fs_cmd "prog 0 $prog_num"
              echo "Switched channel 0 to: $match"
            fi
            ;;
          gain)
            if [ -z "$arg" ]; then
              echo "Usage: midi gain <value>  (e.g. 0.5 to 2.0, default 0.8)" >&2
              exit 2
            fi
            save_state gain "$arg"
            if is_active midi-synth.service; then
              fs_cmd "gain $arg"
            fi
            echo "Set FluidSynth gain to $arg (persisted)"
            ;;
          reverb|rev)
            case "''${arg:-status}" in
              status)
                echo "Reverb active: $(read_state reverb_active true)"
                echo "  room  (synth.reverb.room-size): $(read_state reverb_room 0.5)   [0.0 - 1.0]"
                echo "  damp  (synth.reverb.damp)     : $(read_state reverb_damp 0.3)   [0.0 - 1.0]"
                echo "  width (synth.reverb.width)    : $(read_state reverb_width 0.8)   [0.0 - 100.0]"
                echo "  level (synth.reverb.level)    : $(read_state reverb_level 0.7)   [0.0 - 1.0]"
                echo "  send  (CC 91 on channel 0)    : $(read_state reverb_send default) [0 - 127]"
                ;;
              on)
                save_state reverb_active "true"
                if is_active midi-synth.service; then
                  fs_cmd "set synth.reverb.active true"
                fi
                echo "Reverb: ON (persisted)"
                ;;
              off)
                save_state reverb_active "false"
                if is_active midi-synth.service; then
                  fs_cmd "set synth.reverb.active false"
                fi
                echo "Reverb: OFF (persisted)"
                ;;
              toggle)
                if [ "$(read_state reverb_active true)" = "false" ]; then
                  exec "$0" reverb on
                else
                  exec "$0" reverb off
                fi
                ;;
              room)
                if [ -z "$arg3" ]; then
                  echo "Usage: midi reverb room <0.0-1.0> (default 0.5)" >&2
                  exit 2
                fi
                save_state reverb_room "$arg3"
                if is_active midi-synth.service; then
                  fs_cmd "set synth.reverb.room-size $arg3"
                fi
                echo "Reverb room-size set to $arg3 (persisted)"
                ;;
              damp)
                if [ -z "$arg3" ]; then
                  echo "Usage: midi reverb damp <0.0-1.0> (default 0.3)" >&2
                  exit 2
                fi
                save_state reverb_damp "$arg3"
                if is_active midi-synth.service; then
                  fs_cmd "set synth.reverb.damp $arg3"
                fi
                echo "Reverb damp set to $arg3 (persisted)"
                ;;
              width)
                if [ -z "$arg3" ]; then
                  echo "Usage: midi reverb width <0.0-100.0> (default 0.8)" >&2
                  exit 2
                fi
                save_state reverb_width "$arg3"
                if is_active midi-synth.service; then
                  fs_cmd "set synth.reverb.width $arg3"
                fi
                echo "Reverb width set to $arg3 (persisted)"
                ;;
              level)
                if [ -z "$arg3" ]; then
                  echo "Usage: midi reverb level <0.0-1.0> (default 0.7)" >&2
                  exit 2
                fi
                save_state reverb_level "$arg3"
                if is_active midi-synth.service; then
                  fs_cmd "set synth.reverb.level $arg3"
                fi
                echo "Reverb level set to $arg3 (persisted)"
                ;;
              send)
                if [ -z "$arg3" ]; then
                  echo "Usage: midi reverb send <0-127> (CC 91 on channel 0)" >&2
                  exit 2
                fi
                save_state reverb_send "$arg3"
                if is_active midi-synth.service; then
                  fs_cmd "cc 0 91 $arg3"
                fi
                echo "Reverb send (CC 91) set to $arg3 (persisted)"
                ;;
              reset)
                rm -f "$state_dir"/reverb_{active,room,damp,width,level,send}
                if is_active midi-synth.service; then
                  fs_cmd $'set synth.reverb.active true\nset synth.reverb.room-size 0.5\nset synth.reverb.damp 0.3\nset synth.reverb.width 0.8\nset synth.reverb.level 0.7\ncc 0 91 40'
                fi
                echo "Reverb reset to defaults"
                ;;
              *)
                echo "Usage: midi reverb [status|on|off|toggle|room|damp|width|level|send|reset] [value]" >&2
                exit 2
                ;;
            esac
            ;;
          soundfont|sf)
            state_file="$state_dir/soundfont"
            case "$arg" in
              "")
                echo "Current soundfont: $(read_state soundfont 'piano (soundfont-ydp-grand)')"
                echo "Available: piano (ydp-grand), gm (FluidR3 GM), arachno (Arachno), generaluser (GeneralUser GS), or /path/to/file.sf2"
                ;;
              piano|ydp|ydp-grand|gm|fluid|arachno|generaluser|generaluser-gs|gu)
                save_state soundfont "$arg"
                rm -f "$state_dir/preset"
                echo "Default soundfont set to: $arg"
                if is_active midi-synth.service; then
                  was_local=0; was_mic=0
                  is_active midi-local.service && was_local=1
                  is_active midi-mic.service && was_mic=1
                  systemctl --user restart midi-synth.service
                  [ "$was_local" -eq 1 ] && systemctl --user start midi-local.service
                  [ "$was_mic" -eq 1 ] && systemctl --user start midi-mic.service
                  echo "Restarted midi-synth with '$arg'."
                fi
                ;;
              *)
                if [ ! -f "$arg" ]; then
                  echo "Error: file not found: $arg" >&2
                  exit 1
                fi
                save_state soundfont "$(realpath "$arg")"
                rm -f "$state_dir/preset"
                echo "Default soundfont set to: $(cat "$state_file")"
                if is_active midi-synth.service; then
                  was_local=0; was_mic=0
                  is_active midi-local.service && was_local=1
                  is_active midi-mic.service && was_mic=1
                  systemctl --user restart midi-synth.service
                  [ "$was_local" -eq 1 ] && systemctl --user start midi-local.service
                  [ "$was_mic" -eq 1 ] && systemctl --user start midi-mic.service
                  echo "Restarted midi-synth."
                fi
                ;;
            esac
            ;;
          connect)
            ${midiConnect}/bin/midi-connect
            ;;
          status)
            show_status
            ;;
          -h|--help|help)
            cat <<'EOF'
Usage: midi <command> [args]

Commands:
  status                    Show synth/local/mic state, soundfont & connected keyboards
  local [on|off|toggle]     Enable/disable local playback to speakers/headphones
  mic   [on|off|toggle]     Enable/disable virtual mic "MIDI + Mic" (real mic + MIDI)
  both  [on|off]            Enable or disable both (off releases keyboard completely)
  on                        Shortcut for: midi both on
  off                       Shortcut for: midi both off
  preset [list|<n>|<name>]  List or switch live instrument preset on channel 0
  gain <value>              Set live FluidSynth gain (e.g. 0.5 - 2.0, default 0.8)
  reverb [cmd] [value]      status|on|off|toggle|room|damp|width|level|send|reset
  soundfont [name|path]     piano|gm|arachno|generaluser|/path/to/file.sf2
  connect                   Re-scan and connect plugged-in MIDI keyboards to MidiSynth
EOF
            ;;
          *)
            echo "Unknown command: $cmd (try 'midi help')" >&2
            exit 2
            ;;
        esac
      '';
    in
    {
      home.packages = with pkgs; [
        alsa-utils
        fluidsynth
        soundfont-fluid
        soundfont-ydp-grand
        soundfont-arachno
        soundfont-generaluser-gs
        qpwgraph
        midiConnect
        midiCli
      ];

      systemd.user.services.midi-synth = {
        Unit = {
          Description = "MIDI FluidSynth (isolated PipeWire sink + auto-connect)";
          After = [ "pipewire.service" "pipewire-pulse.service" "wireplumber.service" ];
          Wants = [ "pipewire-pulse.service" ];
        };
        Service = {
          ExecStart = "${midiSynthRunner}";
          Restart = "on-failure";
          RestartSec = 2;
        };
      };

      systemd.user.services.midi-local = {
        Unit = {
          Description = "Route MIDI synth audio to default local output";
          After = [ "midi-synth.service" ];
          BindsTo = [ "midi-synth.service" ];
        };
        Service = {
          ExecStart = "${midiLocalRunner}";
          Restart = "on-failure";
          RestartSec = 2;
        };
      };

      systemd.user.services.midi-mic = {
        Unit = {
          Description = "Merge real microphone and MIDI synth into virtual mic (MIDI + Mic)";
          After = [ "midi-synth.service" ];
          BindsTo = [ "midi-synth.service" ];
        };
        Service = {
          ExecStart = "${midiMicRunner}";
          Restart = "on-failure";
          RestartSec = 2;
        };
      };

      systemd.user.services.midi-restore = {
        Unit = {
          Description = "Restore saved MIDI local/mic state on login";
          After = [ "pipewire.service" "pipewire-pulse.service" "wireplumber.service" ];
          Wants = [ "pipewire-pulse.service" ];
        };
        Service = {
          Type = "oneshot";
          ExecStart = "${midiCli}/bin/midi restore";
          RemainAfterExit = true;
        };
        Install = {
          WantedBy = [ "default.target" ];
        };
      };

      systemd.user.services.midi-watch = {
        Unit = {
          Description = "Restart midi-synth automatically when a MIDI keyboard is plugged in";
          After = [ "pipewire.service" "pipewire-pulse.service" "wireplumber.service" ];
        };
        Service = {
          ExecStart = "${midiWatchRunner}";
          Restart = "on-failure";
          RestartSec = 2;
        };
        Install = {
          WantedBy = [ "default.target" ];
        };
      };
    };
}

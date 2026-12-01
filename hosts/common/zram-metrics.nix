{ pkgs, ... }:
let
  textfileDir = "/var/lib/prometheus-node-exporter-text-files";
in
{
  systemd.services.zram-metrics = {
    description = "Write zram metrics";
    serviceConfig.Type = "oneshot";
    script = ''
      set -eu
      ${pkgs.coreutils}/bin/install -d -m 0775 ${textfileDir}
      out=${textfileDir}/zram.prom
      : > "$out.tmp"
      for dev in /sys/block/zram*; do
        [ -e "$dev/mm_stat" ] || continue
        device=$(${pkgs.coreutils}/bin/basename "$dev")
        disksize=$(${pkgs.coreutils}/bin/cat "$dev/disksize")
        read -r data compr memused _ < "$dev/mm_stat"
        printf 'zram_disksize_bytes{device="%s"} %s\n' "$device" "$disksize" >> "$out.tmp"
        printf 'zram_data_bytes{device="%s"} %s\n' "$device" "$data" >> "$out.tmp"
        printf 'zram_compr_bytes{device="%s"} %s\n' "$device" "$compr" >> "$out.tmp"
        printf 'zram_mem_used_bytes{device="%s"} %s\n' "$device" "$memused" >> "$out.tmp"
      done
      ${pkgs.coreutils}/bin/mv "$out.tmp" "$out"
    '';
  };

  systemd.timers.zram-metrics = {
    wantedBy = [ "timers.target" ];
    timerConfig.OnCalendar = "*:0/5";
  };
}

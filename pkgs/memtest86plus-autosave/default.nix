{ pkgs }:
pkgs.memtest86plus.overrideAttrs (oldAttrs: {
  patches = (oldAttrs.patches or [ ]) ++ [ ./autosave-report.patch ];
})

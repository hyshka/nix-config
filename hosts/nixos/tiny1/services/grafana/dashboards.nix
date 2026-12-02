{ lib, pkgs, ... }:
let
  prometheus = {
    type = "prometheus";
    uid = "prometheus";
  };
  loki = {
    type = "loki";
    uid = "loki";
  };

  refIds = lib.stringToCharacters "ABCDEFGHIJKLMNOPQRSTUVWXYZ";

  promTarget =
    expr: legendFormat: extra:
    {
      inherit expr legendFormat;
      range = true;
    }
    // extra;

  mkTargets =
    datasource: targets:
    lib.imap0 (
      i: target:
      {
        inherit datasource;
        refId = builtins.elemAt refIds i;
      }
      // target
    ) targets;

  colorOverride = name: color: {
    matcher = {
      id = "byName";
      options = name;
    };
    properties = [
      {
        id = "color";
        value = {
          mode = "fixed";
          fixedColor = color;
        };
      }
    ];
  };

  timeseriesDefaults =
    {
      unit,
      min ? null,
      max ? null,
      stacking ? "none",
      fillOpacity ? 40,
      lineInterpolation ? "linear",
      axisLabel ? "",
      thresholds ? {
        mode = "absolute";
        steps = [
          {
            value = 0;
            color = "green";
          }
        ];
      },
      thresholdsStyleMode ? "off",
      colorMode ? "palette-classic",
    }:
    {
      inherit unit thresholds;
      color.mode = colorMode;
      custom = {
        axisBorderShow = false;
        axisCenteredZero = false;
        axisColorMode = "text";
        inherit axisLabel;
        axisPlacement = "auto";
        barAlignment = 0;
        barWidthFactor = 0.6;
        drawStyle = "line";
        inherit fillOpacity;
        gradientMode = "none";
        hideFrom = {
          legend = false;
          tooltip = false;
          viz = false;
        };
        insertNulls = false;
        inherit lineInterpolation;
        lineWidth = 1;
        pointSize = 5;
        scaleDistribution.type = "linear";
        showPoints = "never";
        showValues = false;
        spanNulls = false;
        stacking = {
          group = "A";
          mode = stacking;
        };
        thresholdsStyle.mode = thresholdsStyleMode;
      };
    }
    // lib.optionalAttrs (min != null) { inherit min; }
    // lib.optionalAttrs (max != null) { inherit max; };

  pieDefaults = unit: {
    inherit unit;
    decimals = 0;
    color.mode = "palette-classic";
    custom.hideFrom = {
      legend = false;
      tooltip = false;
      viz = false;
    };
  };

  donutOptions = {
    displayLabels = [ ];
    legend = {
      calcs = [ ];
      displayMode = "list";
      placement = "bottom";
      showLegend = false;
      values = [ "value" ];
    };
    pieType = "donut";
    reduceOptions = {
      calcs = [ "lastNotNull" ];
      fields = "";
      limit = 3;
      values = false;
    };
    sort = "desc";
    tooltip = {
      hideZeros = false;
      mode = "multi";
      sort = "none";
    };
  };

  statOptions = {
    colorMode = "value";
    graphMode = "none";
    justifyMode = "auto";
    orientation = "auto";
    percentChangeColorMode = "standard";
    reduceOptions = {
      calcs = [ "lastNotNull" ];
      fields = "";
      values = false;
    };
    showPercentChange = false;
    text = { };
    textMode = "auto";
    wideLayout = true;
  };

  othersOverride = colorOverride "Others" "#81787be0";

  snapraidErrorOverride =
    {
      name,
      oneLabel ? null,
    }:
    {
      matcher = {
        id = "byName";
        options = name;
      };
      properties = [
        {
          id = "unit";
          value = "short";
        }
        {
          id = "mappings";
          value = [
            {
              type = "value";
              options = {
                "0" = {
                  text = "OK";
                  color = "green";
                  index = 0;
                };
              }
              // lib.optionalAttrs (oneLabel != null) {
                "1" = {
                  text = oneLabel;
                  color = "red";
                  index = 1;
                };
              };
            }
          ];
        }
        {
          id = "thresholds";
          value = {
            mode = "absolute";
            steps = [
              {
                value = 0;
                color = "green";
              }
              {
                value = 1;
                color = "red";
              }
            ];
          };
        }
      ];
    };

  incusPieOptions = donutOptions // {
    legend = donutOptions.legend // {
      displayMode = "table";
      placement = "right";
      showLegend = true;
      values = [
        "value"
        "percent"
      ];
    };
    reduceOptions = donutOptions.reduceOptions // {
      limit = 11;
    };
  };

  mkPanel =
    {
      title,
      type,
      x,
      y,
      w,
      h,
      targets,
      datasource ? prometheus,
      description ? "",
      options ? { },
      defaults ? { },
      overrides ? [ ],
      transformations ? [ ],
      transparent ? false,
    }:
    {
      inherit
        title
        type
        datasource
        description
        options
        transparent
        ;
      gridPos = {
        inherit
          x
          y
          w
          h
          ;
      };
      fieldConfig = {
        inherit defaults overrides;
      };
      targets = mkTargets datasource targets;
    }
    // lib.optionalAttrs (transformations != [ ]) { inherit transformations; };

  mkDashboard =
    {
      title,
      uid,
      rows,
      variables ? [ ],
      timeFrom ? "now-7d",
    }:
    let
      initial = {
        y = 0;
        nextId = 1;
        panels = [ ];
      };
      result = lib.foldl' (
        acc: row:
        let
          rowY = acc.y;
          rowHeight = lib.foldl' (
            m: p: if p.gridPos.y + p.gridPos.h > m then p.gridPos.y + p.gridPos.h else m
          ) 0 row.panels;
          header = {
            id = acc.nextId;
            type = "row";
            inherit (row) title;
            collapsed = false;
            gridPos = {
              x = 0;
              y = rowY;
              w = 24;
              h = 1;
            };
            panels = [ ];
          };
          panels = lib.imap0 (
            i: p:
            p
            // {
              id = acc.nextId + 1 + i;
              gridPos = p.gridPos // {
                y = rowY + 1 + p.gridPos.y;
              };
            }
          ) row.panels;
        in
        {
          y = rowY + rowHeight + 1;
          nextId = acc.nextId + 1 + builtins.length row.panels;
          panels = acc.panels ++ [ header ] ++ panels;
        }
      ) initial rows;
    in
    {
      annotations.list = [
        {
          builtIn = 1;
          datasource = {
            type = "grafana";
            uid = "-- Grafana --";
          };
          enable = true;
          hide = true;
          iconColor = "rgba(0, 211, 255, 1)";
          name = "Annotations & Alerts";
          type = "dashboard";
        }
      ];
      editable = false;
      fiscalYearStartMonth = 0;
      graphTooltip = 0;
      links = [ ];
      panels = result.panels;
      refresh = "1m";
      schemaVersion = 41;
      tags = [ ];
      templating.list = variables;
      time = {
        from = timeFrom;
        to = "now";
      };
      timepicker.refresh_intervals = [
        "5s"
        "10s"
        "30s"
        "1m"
        "5m"
        "15m"
        "30m"
        "1h"
        "2h"
        "1d"
      ];
      timezone = "browser";
      inherit title uid;
      weekStart = "";
    };

  cpuPanel =
    let
      average =
        selector:
        ''sum(irate(node_cpu_seconds_total{host="$host",${selector}}[$__rate_interval])) / scalar(count(count(node_cpu_seconds_total{host="$host"}) by (cpu)))'';
      modes = [
        {
          selector = ''mode="system"'';
          legend = "Busy System";
          color = "#EAB839";
        }
        {
          selector = ''mode="user"'';
          legend = "Busy User";
          color = "#0A437C";
        }
        {
          selector = ''mode="iowait"'';
          legend = "Busy Iowait";
          color = "#890F02";
        }
        {
          selector = ''mode=~".*irq"'';
          legend = "Busy IRQs";
          color = "#6D1F62";
        }
        {
          selector = ''mode!="idle",mode!="user",mode!="system",mode!="iowait",mode!="irq",mode!="softirq"'';
          legend = "Busy Other";
          color = "#6D1F62";
        }
        {
          selector = ''mode="idle"'';
          legend = "Idle";
          color = "#7EB26D";
        }
      ];
    in
    mkPanel {
      title = "CPU Basic";
      description = "Basic CPU info";
      type = "timeseries";
      x = 0;
      y = 0;
      w = 8;
      h = 8;
      targets = map (m: promTarget (average m.selector) m.legend { }) modes;
      defaults = timeseriesDefaults {
        unit = "percentunit";
        min = 0;
        stacking = "percent";
        lineInterpolation = "smooth";
      };
      overrides = map (m: colorOverride m.legend m.color) modes;
      options = {
        legend = {
          calcs = [ ];
          displayMode = "list";
          placement = "bottom";
          showLegend = true;
          width = 250;
        };
        tooltip = {
          hideZeros = false;
          mode = "multi";
          sort = "desc";
        };
      };
    };

  memoryPanel =
    let
      selector = ''host="$host"'';
    in
    mkPanel {
      title = "Memory Basic";
      description = "Resident memory split by use. zram swap is shown in the Swap row.";
      type = "timeseries";
      x = 8;
      y = 0;
      w = 8;
      h = 8;
      targets = [
        (promTarget "node_memory_MemTotal_bytes{${selector}}" "RAM Total" { })
        (promTarget
          "node_memory_MemTotal_bytes{${selector}} - node_memory_MemFree_bytes{${selector}} - (node_memory_Cached_bytes{${selector}} + node_memory_Buffers_bytes{${selector}} + node_memory_SReclaimable_bytes{${selector}})"
          "RAM Used"
          { }
        )
        (promTarget
          "node_memory_Cached_bytes{${selector}} + node_memory_Buffers_bytes{${selector}} + node_memory_SReclaimable_bytes{${selector}}"
          "RAM Cache + Buffer"
          { }
        )
        (promTarget "node_memory_MemFree_bytes{${selector}}" "RAM Free" { })
      ];
      defaults = timeseriesDefaults {
        unit = "bytes";
        min = 0;
        stacking = "normal";
      };
      overrides = [
        (colorOverride "RAM Total" "#E0F9D7")
        (colorOverride "RAM Used" "#C15C17")
        (colorOverride "RAM Free" "#7EB26D")
        (colorOverride "RAM Cache + Buffer" "#052B51")
        {
          matcher = {
            id = "byName";
            options = "RAM Total";
          };
          properties = [
            {
              id = "custom.fillOpacity";
              value = 0;
            }
            {
              id = "custom.stacking";
              value = {
                group = false;
                mode = "normal";
              };
            }
          ];
        }
      ];
      options = {
        legend = {
          calcs = [ ];
          displayMode = "list";
          placement = "bottom";
          showLegend = true;
          width = 350;
        };
        tooltip = {
          hideZeros = false;
          mode = "multi";
          sort = "none";
        };
      };
    };

  swapPanel = mkPanel {
    title = "Swap and zram";
    description = "Swap use on a zram host is compressed RAM, not disk overflow. The apparent figure is what the kernel reports; the footprint is real memory.";
    type = "timeseries";
    x = 0;
    y = 0;
    w = 12;
    h = 8;
    targets = [
      (promTarget ''node_memory_SwapTotal_bytes{host="$host"} - node_memory_SwapFree_bytes{host="$host"}''
        "Swap used"
        { }
      )
      (promTarget ''zram_data_bytes{host="$host"}'' "zram data" { })
      (promTarget ''zram_mem_used_bytes{host="$host"}'' "zram RAM footprint" { })
    ];
    defaults = timeseriesDefaults {
      unit = "bytes";
      min = 0;
      fillOpacity = 20;
    };
    overrides = [
      (colorOverride "Swap used" "#C15C17")
      (colorOverride "zram data" "#8AB8FF")
      (colorOverride "zram RAM footprint" "#73BF69")
    ];
    options = {
      legend = {
        calcs = [ ];
        displayMode = "list";
        placement = "bottom";
        showLegend = true;
      };
      tooltip = {
        hideZeros = false;
        mode = "multi";
        sort = "none";
      };
    };
  };

  swapIOPanel = mkPanel {
    title = "Swap I/O";
    description = "Pages swapped in and out per second. Sustained traffic is the memory pressure signal, not swap occupancy.";
    type = "timeseries";
    x = 12;
    y = 0;
    w = 12;
    h = 8;
    targets = [
      (promTarget ''rate(node_vmstat_pswpin{host="$host"}[5m])'' "Swap in" { })
      (promTarget ''rate(node_vmstat_pswpout{host="$host"}[5m])'' "Swap out" { })
    ];
    defaults = timeseriesDefaults {
      unit = "short";
      min = 0;
      fillOpacity = 10;
      axisLabel = "pages/s";
    };
    overrides = [
      (colorOverride "Swap in" "#73BF69")
      (colorOverride "Swap out" "#F2495C")
    ];
    options = {
      legend = {
        calcs = [ ];
        displayMode = "list";
        placement = "bottom";
        showLegend = true;
      };
      tooltip = {
        hideZeros = false;
        mode = "multi";
        sort = "none";
      };
    };
  };

  systemdPanel =
    let
      selector = ''host="$host"'';
      states = [
        {
          state = "active";
          legend = "Active";
          color = "#73BF69";
        }
        {
          state = "failed";
          legend = "Failed";
          color = "#F2495C";
        }
        {
          state = "inactive";
          legend = "Inactive";
          color = "#FF9830";
        }
      ];
    in
    mkPanel {
      title = "Systemd Units State";
      type = "timeseries";
      x = 16;
      y = 0;
      w = 8;
      h = 8;
      targets = map (
        s: promTarget ''node_systemd_units{${selector},state="${s.state}"}'' s.legend { }
      ) states;
      defaults = timeseriesDefaults {
        unit = "short";
        stacking = "normal";
        axisLabel = "units";
        fillOpacity = 20;
      };
      overrides = [
        (colorOverride "Active" "#73BF69")
        (colorOverride "Failed" "#F2495C")
        (colorOverride "Inactive" "#FF9830")
      ];
      options = {
        legend = {
          calcs = [
            "mean"
            "lastNotNull"
            "max"
            "min"
          ];
          displayMode = "table";
          placement = "bottom";
          showLegend = true;
        };
        tooltip = {
          hideZeros = false;
          mode = "multi";
          sort = "none";
        };
      };
    };

  smartStatusPanel = mkPanel {
    title = "SMART Current Status";
    type = "stat";
    x = 0;
    y = 0;
    w = 24;
    h = 3;
    targets = [
      (promTarget ''min by(device) (smartctl_device_smart_status{host="$host"})'' "{{device}}" {
        range = false;
        instant = true;
      })
    ];
    options = statOptions // {
      colorMode = "value";
      justifyMode = "center";
    };
    defaults = {
      unit = "bool";
      decimals = 0;
      min = 0;
      max = 1;
      mappings = [
        {
          type = "value";
          options = {
            "0" = {
              text = "ERROR";
              color = "dark-red";
              index = 1;
            };
            "1" = {
              text = "OK";
              color = "dark-green";
              index = 0;
            };
          };
        }
      ];
      thresholds = {
        mode = "absolute";
        steps = [
          {
            value = 0;
            color = "red";
          }
          {
            value = 1;
            color = "green";
          }
        ];
      };
      color.mode = "thresholds";
    };
  };

  diskUsagePanel = mkPanel {
    title = "Disk Space Used Basic";
    description = "Disk space used of all filesystems mounted";
    type = "timeseries";
    x = 0;
    y = 3;
    w = 9;
    h = 9;
    targets = [
      (promTarget
        ''100 - ((node_filesystem_avail_bytes{host="$host",device!~'rootfs|lxcfs|tmpfs',mountpoint!~'/nix/store|/mnt/disk.|/run/.+|/var/lib/incus/.+'} * 100) / node_filesystem_size_bytes{host="$host",device!~'rootfs|lxcfs|tmpfs',mountpoint!~'/nix/store|/mnt/disk.|/run/.+|/var/lib/incus/.+'})''
        "{{mountpoint}}"
        {
          step = 240;
        }
      )
    ];
    defaults = timeseriesDefaults {
      unit = "percent";
      min = 0;
      max = 100;
      thresholds = {
        mode = "absolute";
        steps = [
          {
            value = 0;
            color = "green";
          }
          {
            value = 80;
            color = "red";
          }
        ];
      };
    };
    options = {
      legend = {
        calcs = [ ];
        displayMode = "list";
        placement = "bottom";
        showLegend = true;
      };
      tooltip = {
        hideZeros = false;
        mode = "multi";
        sort = "none";
      };
    };
  };

  driveTemperaturePanel = mkPanel {
    title = "Drive Temperature";
    type = "timeseries";
    x = 9;
    y = 3;
    w = 8;
    h = 9;
    targets = [
      (promTarget
        ''avg by(device) (smartctl_device_temperature{host="$host", temperature_type="current"})''
        "{{device}}"
        { }
      )
    ];
    defaults = timeseriesDefaults {
      unit = "celsius";
      fillOpacity = 0;
      thresholds = {
        mode = "absolute";
        steps = [
          {
            value = 0;
            color = "green";
          }
          {
            value = 60;
            color = "#EAB839";
          }
          {
            value = 80;
            color = "red";
          }
        ];
      };
      thresholdsStyleMode = "dashed";
    };
    options = {
      legend = {
        calcs = [ ];
        displayMode = "list";
        placement = "bottom";
        showLegend = true;
      };
      tooltip = {
        hideZeros = false;
        mode = "single";
        sort = "none";
      };
    };
  };

  nvmeSparePanel = mkPanel {
    title = "NVMe Available Spare";
    type = "gauge";
    x = 17;
    y = 3;
    w = 7;
    h = 9;
    targets = [
      (promTarget ''min by(device) (smartctl_device_available_spare{host="$host", device=~"nvme.+"})''
        "{{device}}"
        {
          range = false;
          instant = true;
        }
      )
    ];
    options = {
      barShape = "flat";
      barWidthFactor = 0.5;
      effects = {
        barGlow = false;
        centerGlow = false;
        gradient = false;
      };
      endpointMarker = "point";
      minVizHeight = 75;
      minVizWidth = 75;
      orientation = "auto";
      reduceOptions = {
        calcs = [ "lastNotNull" ];
        fields = "";
        values = false;
      };
      segmentCount = 1;
      segmentSpacing = 0.3;
      shape = "gauge";
      showThresholdLabels = false;
      showThresholdMarkers = true;
      sizing = "auto";
      sparkline = false;
      textMode = "auto";
    };
    defaults = {
      unit = "percent";
      min = 0;
      max = 100;
      thresholds = {
        mode = "absolute";
        steps = [
          {
            value = 0;
            color = "red";
          }
          {
            value = 20;
            color = "orange";
          }
          {
            value = 80;
            color = "green";
          }
        ];
      };
      color.mode = "thresholds";
    };
  };

  incusRow =
    let
      pie =
        {
          title,
          x,
          top,
          total,
          unit,
        }:
        mkPanel {
          inherit title x;
          type = "piechart";
          y = 0;
          w = 8;
          h = 9;
          transparent = true;
          targets = [
            (promTarget top "{{name}}" {
              range = false;
              instant = true;
            })
            (promTarget "sum(${total}) - sum(${top})" "Others" {
              range = false;
              instant = true;
            })
          ];
          options = incusPieOptions;
          defaults = pieDefaults unit;
          overrides = [ othersOverride ];
        };
      cpuUsage = ''sum by (name) (increase(incus_cpu_seconds_total{mode!="idle", host="$host"}[$__range]))'';
      memoryUsage = ''incus_memory_MemTotal_bytes{host="$host"} - incus_memory_MemFree_bytes{host="$host"} - incus_memory_Cached_bytes{host="$host"}'';
      rootfsUsage = ''incus_filesystem_size_bytes{host="$host", mountpoint="/"} - incus_filesystem_avail_bytes{host="$host", mountpoint="/"}'';
    in
    {
      title = "Incus";
      panels = [
        (pie {
          title = "Top CPU usage";
          x = 0;
          top = "topk(10, ${cpuUsage})";
          total = cpuUsage;
          unit = "s";
        })
        (pie {
          title = "Top memory usage";
          x = 8;
          top = "topk(10, ${memoryUsage})";
          total = memoryUsage;
          unit = "bytes";
        })
        (pie {
          title = "Top VM rootfs usage";
          x = 16;
          top = "topk(10, ${rootfsUsage})";
          total = rootfsUsage;
          unit = "bytes";
        })
      ];
    };

  commonRows = [
    {
      title = "System";
      panels = [
        cpuPanel
        memoryPanel
        systemdPanel
      ];
    }
    {
      title = "Swap";
      panels = [
        swapPanel
        swapIOPanel
      ];
    }
    {
      title = "Disks";
      panels = [
        smartStatusPanel
        diskUsagePanel
        driveTemperaturePanel
        nvmeSparePanel
      ];
    }
    incusRow
  ];

  resticRow = {
    title = "Restic";
    panels = [
      (mkPanel {
        title = "Backup size";
        type = "timeseries";
        x = 0;
        y = 0;
        w = 10;
        h = 8;
        targets = [
          (promTarget
            ''max by (client_hostname) (restic_backup_size_total{client_username="root",client_hostname="$host"})''
            "{{client_hostname}}"
            { }
          )
        ];
        defaults = timeseriesDefaults {
          unit = "decbytes";
          min = 0;
          stacking = "normal";
          fillOpacity = 30;
        };
        options = {
          legend = {
            calcs = [ ];
            displayMode = "list";
            placement = "bottom";
            showLegend = true;
          };
          tooltip = {
            hideZeros = false;
            mode = "multi";
            sort = "none";
          };
        };
      })
      (mkPanel {
        title = "Last backup";
        type = "table";
        x = 10;
        y = 0;
        w = 10;
        h = 8;
        targets = [
          (promTarget
            ''max by (client_hostname) (restic_backup_timestamp{client_username="root",client_hostname="$host"}) * 1000''
            "{{client_hostname}}"
            {
              range = false;
              instant = true;
              format = "table";
            }
          )
          (promTarget
            ''time() - max by (client_hostname) (restic_backup_timestamp{client_username="root",client_hostname="$host"})''
            "{{client_hostname}}"
            {
              range = false;
              instant = true;
              format = "table";
            }
          )
        ];
        transformations = [
          {
            id = "merge";
            options = { };
          }
          {
            id = "organize";
            options = {
              excludeByName = {
                Time = true;
                client_username = true;
              };
              indexByName = { };
              renameByName = {
                "Value #A" = "last_backup";
                "Value #B" = "last_backup_since";
              };
            };
          }
        ];
        options = {
          cellHeight = "sm";
          showHeader = true;
          sortBy = [
            {
              desc = false;
              displayName = "client_hostname";
            }
          ];
          zebraStriping = false;
        };
        defaults = {
          unit = "none";
          thresholds = {
            mode = "absolute";
            steps = [
              {
                value = 0;
                color = "green";
              }
            ];
          };
          color.mode = "thresholds";
          custom = {
            align = "auto";
            cellOptions.type = "auto";
            filterable = false;
            footer.reducers = [ ];
            inspect = false;
          };
        };
        overrides = [
          {
            matcher = {
              id = "byName";
              options = "last_backup";
            };
            properties = [
              {
                id = "unit";
                value = "dateTimeAsIso";
              }
            ];
          }
          {
            matcher = {
              id = "byName";
              options = "last_backup_since";
            };
            properties = [
              {
                id = "custom.cellOptions";
                value = {
                  mode = "gradient";
                  type = "color-background";
                };
              }
              {
                id = "unit";
                value = "s";
              }
              {
                id = "thresholds";
                value = {
                  mode = "absolute";
                  steps = [
                    {
                      color = "green";
                      value = 0;
                    }
                    {
                      color = "yellow";
                      value = 604800;
                    }
                    {
                      color = "red";
                      value = 1209600;
                    }
                  ];
                };
              }
            ];
          }
        ];
      })
    ];
  };

  snapraidStat =
    {
      title,
      x,
      prefix,
      selector ? "",
    }:
    mkPanel {
      inherit title x;
      type = "stat";
      y = 0;
      w = 8;
      h = 8;
      targets = [
        (promTarget "snapraid_${prefix}_last_ran${selector}" "Last ran" {
          range = false;
          instant = true;
        })
        (promTarget "snapraid_${prefix}_file_errors${selector}" "File errors" {
          range = false;
          instant = true;
        })
        (promTarget "snapraid_${prefix}_io_errors${selector}" "IO errors" {
          range = false;
          instant = true;
        })
        (promTarget "snapraid_${prefix}_data_errors${selector}" "Data errors" {
          range = false;
          instant = true;
        })
        (promTarget "snapraid_${prefix}_exit_status" "Exit status" {
          range = false;
          instant = true;
        })
        (promTarget "snapraid_${prefix}_completion_percent" "Completion percent" {
          range = false;
          instant = true;
        })
      ];
      options = statOptions;
      defaults = {
        thresholds = {
          mode = "absolute";
          steps = [
            {
              value = 0;
              color = "green";
            }
          ];
        };
        color.mode = "thresholds";
      };
      overrides = [
        {
          matcher = {
            id = "byName";
            options = "Last ran";
          };
          properties = [
            {
              id = "unit";
              value = "dateTimeAsUS";
            }
            {
              id = "thresholds";
              value = {
                mode = "absolute";
                steps = [
                  {
                    value = 0;
                    color = "green";
                  }
                ];
              };
            }
          ];
        }
        (snapraidErrorOverride { name = "File errors"; })
        (snapraidErrorOverride { name = "IO errors"; })
        (snapraidErrorOverride { name = "Data errors"; })
        (snapraidErrorOverride {
          name = "Exit status";
          oneLabel = "ERROR";
        })
        {
          matcher = {
            id = "byName";
            options = "Completion percent";
          };
          properties = [
            {
              id = "unit";
              value = "percent";
            }
            {
              id = "thresholds";
              value = {
                mode = "absolute";
                steps = [
                  {
                    value = 0;
                    color = "yellow";
                  }
                  {
                    value = 100;
                    color = "green";
                  }
                ];
              };
            }
          ];
        }
      ];
    };

  snapraidRow = {
    title = "Snapraid";
    panels = [
      (snapraidStat {
        title = "Last Sync";
        x = 0;
        prefix = "sync";
        selector = ''{host="$host"}'';
      })
      (snapraidStat {
        title = "Last Scrub";
        x = 8;
        prefix = "scrub";
        selector = ''{host="$host"}'';
      })
    ];
  };

  syncthingRow = {
    title = "Syncthing";
    panels = [
      (mkPanel {
        title = "Folder State";
        type = "stat";
        x = 0;
        y = 0;
        w = 12;
        h = 8;
        targets = [
          (promTarget ''max by(folder) (syncthing_model_folder_state{host="$host"})'' "{{folder}}" { })
        ];
        options = statOptions;
        defaults = {
          mappings = [
            {
              type = "value";
              options = {
                "0" = {
                  text = "In Sync";
                  color = "green";
                  index = 0;
                };
                "1" = {
                  text = "Scanning";
                  color = "blue";
                  index = 1;
                };
                "2" = {
                  text = "Scan-Waiting";
                  color = "yellow";
                  index = 2;
                };
                "3" = {
                  text = "Sync-Waiting";
                  color = "yellow";
                  index = 3;
                };
                "4" = {
                  text = "Sync-Preparing";
                  color = "yellow";
                  index = 4;
                };
                "5" = {
                  text = "Syncing";
                  color = "blue";
                  index = 5;
                };
                "6" = {
                  text = "Cleaning";
                  color = "blue";
                  index = 6;
                };
                "7" = {
                  text = "Clean-Waiting";
                  color = "yellow";
                  index = 7;
                };
                "8" = {
                  text = "Error";
                  color = "red";
                  index = 8;
                };
                "9" = {
                  text = "Unknown";
                  color = "red";
                  index = 9;
                };
              };
            }
          ];
          thresholds = {
            mode = "absolute";
            steps = [
              {
                value = 0;
                color = "green";
              }
            ];
          };
          color.mode = "thresholds";
        };
      })
    ];
  };

  sshPie =
    {
      title,
      x,
      expr,
    }:
    mkPanel {
      inherit title x;
      type = "piechart";
      datasource = loki;
      y = 0;
      w = 8;
      h = 8;
      targets = [
        {
          expr = expr;
          legendFormat = "{{user}}";
          range = false;
          instant = true;
          queryType = "instant";
        }
      ];
      options = donutOptions // {
        legend = donutOptions.legend // {
          displayMode = "table";
          placement = "right";
          showLegend = true;
          values = [
            "value"
            "percent"
          ];
        };
        reduceOptions = donutOptions.reduceOptions // {
          calcs = [ "sum" ];
          limit = 10;
        };
      };
      defaults = pieDefaults "short";
    };

  sshRow = {
    title = "SSH";
    panels = [
      (sshPie {
        title = "SSH Session Opened by User";
        x = 0;
        expr = ''sum by (user) (count_over_time({job="systemd-journal", host="$host", unit="sshd.service"} |= "Accepted" | regexp `Accepted \w+ for (?P<user>\S+) from` [$__range]))'';
      })
      (sshPie {
        title = "SSH Failed Attempt by User";
        x = 8;
        expr = ''sum by (user) (count_over_time({job="systemd-journal", host="$host", unit="sshd.service"} |= "Failed password for" | regexp `Failed password for (invalid user )?(?P<user>\S+) from` [$__range]))'';
      })
    ];
  };

  hostVariable = {
    name = "host";
    type = "query";
    datasource = prometheus;
    definition = "label_values(node_uname_info, host)";
    query = {
      query = "label_values(node_uname_info, host)";
      refId = "StandardVariableQuery";
    };
    refresh = 1;
    sort = 1;
    multi = false;
    includeAll = false;
    current = {
      selected = true;
      text = "tiny1";
      value = "tiny1";
    };
    hide = 0;
  };

  fleetUpPanel = mkPanel {
    title = "Scrape targets";
    type = "state-timeline";
    x = 0;
    y = 0;
    w = 24;
    h = 8;
    targets = [
      (promTarget "max by (job) (up)" "{{job}}" { })
    ];
    options = {
      alignValue = "left";
      legend = {
        calcs = [ ];
        displayMode = "list";
        placement = "bottom";
        showLegend = true;
        width = 500;
      };
      mergeValues = true;
      rowHeight = 0.9;
      showValue = "never";
      tooltip = {
        mode = "single";
        sort = "none";
      };
    };
    defaults = {
      unit = "short";
      mappings = [
        {
          type = "value";
          options = {
            "0" = {
              text = "DOWN";
              color = "red";
              index = 1;
            };
            "1" = {
              text = "UP";
              color = "green";
              index = 0;
            };
          };
        }
      ];
      thresholds = {
        mode = "absolute";
        steps = [
          {
            value = 0;
            color = "red";
          }
          {
            value = 1;
            color = "green";
          }
        ];
      };
      color.mode = "thresholds";
      custom = {
        fillOpacity = 40;
        lineWidth = 1;
      };
    };
  };

  fleetCpuPanel = mkPanel {
    title = "CPU used";
    type = "timeseries";
    x = 0;
    y = 0;
    w = 6;
    h = 7;
    targets = [
      (promTarget
        ''100 * (1 - avg by (host) (irate(node_cpu_seconds_total{mode="idle"}[$__rate_interval])))''
        "{{host}}"
        { }
      )
    ];
    defaults = timeseriesDefaults {
      unit = "percent";
      min = 0;
      max = 100;
      fillOpacity = 10;
    };
    options = {
      legend = {
        calcs = [ ];
        displayMode = "list";
        placement = "bottom";
        showLegend = true;
      };
      tooltip = {
        hideZeros = false;
        mode = "multi";
        sort = "desc";
      };
    };
  };

  fleetMemoryPanel = mkPanel {
    title = "Memory used";
    type = "timeseries";
    x = 6;
    y = 0;
    w = 6;
    h = 7;
    targets = [
      (promTarget "100 * (1 - node_memory_MemAvailable_bytes / node_memory_MemTotal_bytes)" "{{host}}"
        { }
      )
    ];
    defaults = timeseriesDefaults {
      unit = "percent";
      min = 0;
      max = 100;
      fillOpacity = 10;
    };
    options = {
      legend = {
        calcs = [ ];
        displayMode = "list";
        placement = "bottom";
        showLegend = true;
      };
      tooltip = {
        hideZeros = false;
        mode = "multi";
        sort = "desc";
      };
    };
  };

  fleetPressurePanel = mkPanel {
    title = "Memory pressure";
    description = "Percentage of time tasks were stalled waiting for memory, from PSI. Occupancy alone is not pressure.";
    type = "timeseries";
    x = 12;
    y = 0;
    w = 6;
    h = 7;
    targets = [
      (promTarget "100 * rate(node_pressure_memory_stalled_seconds_total[5m])" "{{host}}" { })
    ];
    defaults = timeseriesDefaults {
      unit = "percent";
      min = 0;
      fillOpacity = 10;
    };
    options = {
      legend = {
        calcs = [ ];
        displayMode = "list";
        placement = "bottom";
        showLegend = true;
      };
      tooltip = {
        hideZeros = false;
        mode = "multi";
        sort = "desc";
      };
    };
  };

  fleetRootPanel = mkPanel {
    title = "Root filesystem used";
    type = "timeseries";
    x = 18;
    y = 0;
    w = 6;
    h = 7;
    targets = [
      (promTarget
        ''100 * (1 - node_filesystem_avail_bytes{host=~".+",mountpoint="/"} / node_filesystem_size_bytes{host=~".+",mountpoint="/"})''
        "{{host}}"
        { }
      )
    ];
    defaults = timeseriesDefaults {
      unit = "percent";
      min = 0;
      max = 100;
      fillOpacity = 10;
    };
    options = {
      legend = {
        calcs = [ ];
        displayMode = "list";
        placement = "bottom";
        showLegend = true;
      };
      tooltip = {
        hideZeros = false;
        mode = "multi";
        sort = "desc";
      };
    };
  };

  fleetPoolPanel = mkPanel {
    title = "Incus storage pools";
    type = "table";
    x = 0;
    y = 0;
    w = 12;
    h = 7;
    targets = [
      (promTarget
        ''100 * incus_storage_pool_used_bytes{host=~".+"} / incus_storage_pool_size_bytes{host=~".+"}''
        "{{pool}}"
        {
          range = false;
          instant = true;
          format = "table";
        }
      )
    ];
    transformations = [
      {
        id = "organize";
        options = {
          excludeByName = {
            Time = true;
            job = true;
          };
          indexByName = { };
          renameByName = {
            Value = "used %";
          };
        };
      }
    ];
    options = {
      cellHeight = "sm";
      showHeader = true;
      sortBy = [ ];
      zebraStriping = false;
    };
    defaults = {
      unit = "percent";
      thresholds = {
        mode = "absolute";
        steps = [
          {
            value = 0;
            color = "green";
          }
          {
            value = 80;
            color = "yellow";
          }
          {
            value = 90;
            color = "red";
          }
        ];
      };
      color.mode = "thresholds";
      custom = {
        align = "auto";
        cellOptions.type = "auto";
        filterable = false;
        footer.reducers = [ ];
        inspect = false;
      };
    };
  };

  fleetFailedUnitsPanel = mkPanel {
    title = "Failed systemd units";
    type = "table";
    x = 12;
    y = 0;
    w = 12;
    h = 7;
    targets = [
      (promTarget ''node_systemd_unit_state{state="failed"} == 1'' "{{name}}" {
        range = false;
        instant = true;
        format = "table";
      })
    ];
    transformations = [
      {
        id = "organize";
        options = {
          excludeByName = {
            Time = true;
            job = true;
            state = true;
            type = true;
          };
          indexByName = { };
          renameByName = {
            Value = "failed";
            name = "unit";
          };
        };
      }
    ];
    options = {
      cellHeight = "sm";
      showHeader = true;
      sortBy = [ ];
      zebraStriping = false;
    };
    defaults = {
      unit = "short";
      thresholds = {
        mode = "absolute";
        steps = [
          {
            value = 0;
            color = "green";
          }
          {
            value = 1;
            color = "red";
          }
        ];
      };
      color.mode = "thresholds";
      custom = {
        align = "auto";
        cellOptions.type = "auto";
        filterable = false;
        footer.reducers = [ ];
        inspect = false;
      };
    };
  };

  fleetBackupPanel = mkPanel {
    title = "Backup age";
    type = "table";
    x = 16;
    y = 0;
    w = 8;
    h = 8;
    targets = [
      (promTarget
        ''(time() - max by (client_hostname) (restic_backup_timestamp{client_username="root"})) / 3600''
        "{{client_hostname}}"
        {
          range = false;
          instant = true;
          format = "table";
        }
      )
    ];
    transformations = [
      {
        id = "organize";
        options = {
          excludeByName = {
            Time = true;
          };
          indexByName = { };
          renameByName = {
            Value = "age";
            client_hostname = "client";
          };
        };
      }
    ];
    options = {
      cellHeight = "sm";
      showHeader = true;
      sortBy = [ ];
      zebraStriping = false;
    };
    defaults = {
      unit = "h";
      decimals = 1;
      thresholds = {
        mode = "absolute";
        steps = [
          {
            value = 0;
            color = "green";
          }
          {
            value = 26;
            color = "yellow";
          }
          {
            value = 48;
            color = "red";
          }
        ];
      };
      color.mode = "thresholds";
      custom = {
        align = "auto";
        cellOptions.type = "auto";
        filterable = false;
        footer.reducers = [ ];
        inspect = false;
      };
    };
  };

  fleetRows = [
    {
      title = "Targets";
      panels = [ fleetUpPanel ];
    }
    {
      title = "Hosts";
      panels = [
        fleetCpuPanel
        fleetMemoryPanel
        fleetPressurePanel
        fleetRootPanel
      ];
    }
    {
      title = "Capacity";
      panels = [
        fleetPoolPanel
        fleetFailedUnitsPanel
      ];
    }
    {
      title = "Maintenance";
      panels = [
        (snapraidStat {
          title = "Snapraid Sync";
          x = 0;
          prefix = "sync";
        })
        (snapraidStat {
          title = "Snapraid Scrub";
          x = 8;
          prefix = "scrub";
        })
        fleetBackupPanel
      ];
    }
  ];

  hostDashboard = mkDashboard {
    title = "Host Monitoring";
    uid = "4b792dc9-fc88-4335-bebe-4c4f9c06a33e";
    variables = [ hostVariable ];
    rows = commonRows ++ [
      resticRow
      snapraidRow
      syncthingRow
      sshRow
    ];
  };

  fleetDashboard = mkDashboard {
    title = "Fleet Monitoring";
    uid = "fleetmon1";
    timeFrom = "now-24h";
    rows = fleetRows;
  };

  dashboardDir = pkgs.runCommand "grafana-dashboards" { } ''
    mkdir -p $out
    cp ${pkgs.writeText "host.json" (builtins.toJSON hostDashboard)} $out/host.json
    cp ${pkgs.writeText "fleet.json" (builtins.toJSON fleetDashboard)} $out/fleet.json
  '';
in
{
  services.grafana.provision.dashboards.settings = {
    apiVersion = 1;
    providers = [
      {
        name = "nix";
        type = "file";
        disableDeletion = false;
        allowUiUpdates = false;
        updateIntervalSeconds = 60;
        options.path = dashboardDir;
      }
    ];
  };
}

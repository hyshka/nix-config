{ lib }:
{
  promTarget =
    expr: legendFormat: extra:
    {
      inherit expr legendFormat;
      range = true;
    }
    // extra;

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
}

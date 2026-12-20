module PickupsHelper
  # Sequential blue, from the fewest pickups to the most. Both ramps pass
  # the dataviz palette validator in ordinal mode, against #f2f3f0 (light
  # basemap land) and #0e0e0e (dark).
  # Dark mode starts at the dark end, so a quiet cell sits near the surface.
  HEAT_RAMP = {
    light: %w[#6aabf1 #338ced #2370cd #1757ac #0e3d7e],
    dark:  %w[#0f4a96 #2370cd #338ced #6aabf1 #b6d5f8]
  }.freeze

  def heat_gradient(ramp) = "background: linear-gradient(to right, #{ramp.join(', ')})"
end

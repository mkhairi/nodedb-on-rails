module SocialNodesHelper
  # Categorical slots 1-3 of the dataviz default palette. Three is the most
  # that pass its validator with every pair checked (--pairs all), as the
  # 3D graph puts any community beside any other. Light mode warns on the
  # orange and aqua contrast, so the names beside each node and the
  # communities table carry identity. Community 4 and on are muted.
  COMMUNITY_COLORS = {
    light: %w[#257de0 #f47230 #00b894],
    dark:  %w[#338ced #e76624 #00a888]
  }.freeze

  # A swatch per theme for community i. Past the slots it takes the
  # graph's muted node colour (palette().muted in helpers/graph_style.js).
  def community_swatch(i)
    return tag.span(class: "inline-block size-3 rounded-full bg-[#616c77] dark:bg-[#7b8794]", "aria-hidden": true) unless i < COMMUNITY_COLORS[:light].size

    safe_join(COMMUNITY_COLORS.map do |theme, colors|
      tag.span(class: "size-3 rounded-full #{theme == :light ? 'inline-block dark:hidden' : 'hidden dark:inline-block'}", style: "background: #{colors[i]}", "aria-hidden": true)
    end)
  end
end

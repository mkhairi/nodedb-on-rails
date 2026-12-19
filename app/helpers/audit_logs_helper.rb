module AuditLogsHelper
  # Exact: a float of seconds can lose the last millisecond.
  def commit_time(ms) = Time.at(0, ms.to_i, :millisecond).utc.strftime("%Y-%m-%d %H:%M:%S.%L")

  # One lane per entry and one column per commit, oldest left and top. Commits
  # sit evenly apart, so two commits a millisecond apart stay readable. A bar
  # runs from a version's commit to the next commit of its entry: a
  # correction, a delete, or the right edge. The SVG only draws. Turbo reads
  # link.href as a string, and an SVG link's href is an object, so the links
  # are HTML and lie over the SVG. A column lists the log as of its commit,
  # and a bar opens the entry as of its commit. lanes: [[log, versions]],
  # oldest version first, tombstones included.
  def commit_timeline(lanes, as_of: nil, width: 720, gutter: 180, lane: 22)
    commits = lanes.flat_map { |_, versions| versions.map { |v| v["_ts_system"].to_i } }.uniq.sort
    return if commits.empty?

    step   = (width - gutter).fdiv(commits.size)
    x      = commits.each_with_index.to_h { |ts, i| [ ts, gutter + i * step ] }
    plot   = lanes.size * lane
    height = plot + 18
    at     = as_of && commits.select { |ts| ts <= as_of }.last
    place  = ->(left, top, w, h) { format("left: %.3f%%; top: %.3f%%; width: %.3f%%; height: %.3f%%", left * 100 / width, top * 100.0 / height, w * 100 / width, h * 100.0 / height) }
    link   = "absolute focus-visible:outline-2 focus-visible:outline-foreground"
    bars   = []
    rows   = lanes.each_with_index.map do |(log, versions), i|
      marks = timeline_marks(versions, x, at, width)
      bars.concat(marks.reject { |m| m[:tombstone] }.map { |m| [ log, i * lane, m ] })
      label = tag.text("#{log.actor} · #{log.action}".truncate(26), x: 0, y: i * lane + 15, class: "fill-current text-xs")
      tag.g(safe_join([ label, *marks.map { |m| timeline_mark(m, i * lane) } ]), data: { lane: log.id })
    end
    band = tag.rect(x: x[at].round(1), y: 0, width: step.round(1), height: plot, class: "fill-foreground/10", data: { as_of: at }) if at
    axis = [ tag.text(commit_time(commits.first), x: gutter, y: plot + 14, class: "fill-muted-foreground text-[10px]"),
             tag.text(commit_time(commits.last), x: width, y: plot + 14, "text-anchor": "end", class: "fill-muted-foreground text-[10px]") ]
    svg  = tag.svg(safe_join([ band, *rows, *axis ].compact), viewBox: "0 0 #{width} #{height}", class: "block w-full", "aria-hidden": true)
    columns = commits.map do |ts|
      link_to "", audit_logs_path(as_of: ts), class: "#{link} hover:bg-foreground/5", style: place.(x[ts], 0, step, plot), data: { turbo_frame: "_top" },
              title: "#{commit_time(ts)}: list as of this commit", "aria-label": "List as of #{commit_time(ts)}"
    end
    links = bars.map do |log, top, m|
      link_to "", audit_log_path(log, as_of: m[:ts]), class: "#{link} rounded-sm", style: place.(m[:left], top + 6, [ m[:right] - m[:left], 3 ].max, 10),
              data: { turbo_frame: "_top", lane: log.id }, title: "#{commit_time(m[:ts])}#{' (correction)' if m[:correction]}",
              "aria-label": "#{log.actor} · #{log.action} as of #{commit_time(m[:ts])}#{' (listed)' if m[:visible]}"
    end
    tag.div(safe_join([ svg, *columns, *links ]), class: "relative", role: "group",
            "aria-label": "#{pluralize(commits.size, 'commit')} of #{pluralize(lanes.size, 'entry')}, oldest left and top")
  end

  # The context is free text that is JSON in most entries.
  def pretty_context(text)
    JSON.pretty_generate(JSON.parse(text.to_s))
  rescue JSON::ParserError
    text
  end

  def timeline_marks(versions, x, at, width)
    versions.each_with_index.map do |version, i|
      ts    = version["_ts_system"].to_i
      after = versions[i + 1]&.dig("_ts_system")&.to_i
      { ts: ts, left: x[ts], right: after ? x[after] : width, tombstone: tombstone?(version),
        # A version right after a delete re-creates the entry.
        correction: i.positive? && !tombstone?(versions[i - 1]),
        visible: at ? ts <= at && (after.nil? || after > at) : after.nil? }
    end
  end

  def timeline_mark(mark, top)
    left = mark[:left].round(1)
    return tag.line(x1: left, x2: left, y1: top + 3, y2: top + 19, class: "stroke-destructive", "stroke-width": 2, data: { deleted: true }) if mark[:tombstone]

    bar = tag.rect(x: left, y: top + 6, width: [ mark[:right] - mark[:left], 3 ].max.round(1), height: 10, rx: 2,
                   class: (mark[:visible] ? "fill-foreground" : "fill-muted-foreground"), data: { version: true, ts: mark[:ts], visible: (true if mark[:visible]) })
    dot = tag.circle(cx: left, cy: top + 11, r: 4, class: "fill-foreground stroke-background", data: { correction: true }) if mark[:correction]
    safe_join([ bar, dot ].compact)
  end

  def tombstone?(version) = version["_ts_valid_until"].to_i == NodeDB::Bitemporal::TOMBSTONE_VALID_UNTIL
end

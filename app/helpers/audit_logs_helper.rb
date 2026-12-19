module AuditLogsHelper
  # Exact: a float of seconds can lose the last millisecond.
  def commit_time(ms) = Time.at(0, ms.to_i, :millisecond).utc.strftime("%Y-%m-%d %H:%M:%S.%L")

  # One lane per entry and one column per commit, oldest left. Commits sit
  # evenly apart, so two commits a millisecond apart stay readable. A bar runs
  # from a version's commit to the next commit of its entry: a correction, a
  # delete, or the right edge. A column lists the log as of its commit, and a
  # bar opens the entry as of its commit. lanes: [[log, versions]], tombstones
  # included.
  def commit_timeline(lanes, as_of: nil, width: 720, gutter: 180, lane: 22)
    commits = lanes.flat_map { |_, versions| versions.map { |v| v["_ts_system"].to_i } }.uniq.sort
    return if commits.empty?

    step   = (width - gutter).fdiv(commits.size)
    x      = commits.each_with_index.to_h { |ts, i| [ ts, (gutter + i * step).round(1) ] }
    height = lanes.size * lane
    at     = as_of && commits.select { |ts| ts <= as_of }.last
    columns = commits.map do |ts|
      link_to audit_logs_path(as_of: ts), data: { turbo_frame: "_top" }, "aria-label": "List as of #{commit_time(ts)}" do
        tag.rect(x: x[ts], y: 0, width: step.round(1), height: height, class: "fill-transparent hover:fill-muted") + tag.title("#{commit_time(ts)}: list as of this commit")
      end
    end
    band = tag.rect(x: x[at], y: 0, width: step.round(1), height: height, class: "fill-foreground/10", data: { as_of: true }) if at
    rows = lanes.each_with_index.map { |(log, versions), i| timeline_lane(log, versions.sort_by { |v| v["_ts_system"].to_i }, i * lane, x, at, width) }
    axis = [ tag.text(commit_time(commits.first), x: gutter, y: height + 14, class: "fill-muted-foreground text-[10px]"),
             tag.text(commit_time(commits.last), x: width, y: height + 14, "text-anchor": "end", class: "fill-muted-foreground text-[10px]") ]
    tag.svg(safe_join([ *columns, band, *rows, *axis ].compact), viewBox: "0 0 #{width} #{height + 18}", class: "w-full",
            role: "group", "aria-label": "#{pluralize(commits.size, 'commit')} of #{pluralize(lanes.size, 'entry')}, oldest left")
  end

  # The context is free text that is JSON in most entries.
  def pretty_context(text)
    JSON.pretty_generate(JSON.parse(text.to_s))
  rescue JSON::ParserError
    text
  end

  private

  def timeline_lane(log, versions, top, x, at, width)
    label = tag.text("#{log.actor} · #{log.action}".truncate(26), x: 0, y: top + 15, class: "fill-current text-xs")
    marks = versions.each_with_index.map do |version, i|
      ts   = version["_ts_system"].to_i
      next tag.line(x1: x[ts], x2: x[ts], y1: top + 3, y2: top + 19, class: "stroke-destructive", "stroke-width": 2, data: { deleted: true }) if tombstone?(version)

      after   = versions[i + 1]&.dig("_ts_system")&.to_i
      visible = at ? ts <= at && (after.nil? || after > at) : after.nil?
      link_to audit_log_path(log, as_of: ts), data: { turbo_frame: "_top" }, "aria-label": "#{log.actor} · #{log.action} as of #{commit_time(ts)}" do
        tag.rect(x: x[ts], y: top + 6, width: [ (after ? x[after] : width) - x[ts], 3 ].max.round(1), height: 10, rx: 2,
                 class: (visible ? "fill-foreground" : "fill-muted-foreground/40"), data: { version: true, visible: (true if visible) }) +
          (i.positive? ? tag.circle(cx: x[ts], cy: top + 11, r: 4, class: "fill-foreground stroke-background", data: { correction: true }) : "".html_safe) +
          tag.title("#{commit_time(ts)}#{' (correction)' if i.positive?}")
      end
    end
    tag.g(safe_join([ label, *marks ]), data: { lane: log.id })
  end

  def tombstone?(version) = version["_ts_valid_until"].to_i == NodeDB::Bitemporal::TOMBSTONE_VALID_UNTIL
end

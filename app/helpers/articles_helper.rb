module ArticlesHelper
  # Each status has its own icon shape, so color is never the only sign.
  STATUS_LOOK = {
    "draft"     => [ "ti-circle-dashed", "text-muted-foreground group-aria-[current=page]:text-foreground" ],
    "review"    => [ "ti-circle-half-2", "text-amber-700 dark:text-amber-400" ],
    "published" => [ "ti-circle-check",  "text-emerald-700 dark:text-emerald-400" ]
  }.freeze

  def status_icon(status)
    icon, color = STATUS_LOOK.fetch(status, STATUS_LOOK["draft"])
    tag.i(class: "ti #{icon} shrink-0 #{color}", "aria-hidden": true)
  end

  def status_color(status) = STATUS_LOOK.fetch(status, STATUS_LOOK["draft"]).last
end

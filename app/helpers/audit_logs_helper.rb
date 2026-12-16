module AuditLogsHelper
  # Exact: a float of seconds can lose the last millisecond.
  def commit_time(ms) = Time.at(0, ms.to_i, :millisecond).utc.strftime("%Y-%m-%d %H:%M:%S.%L")

  # The context is free text that is JSON in most entries.
  def pretty_context(text)
    JSON.pretty_generate(JSON.parse(text.to_s))
  rescue JSON::ParserError
    text
  end
end

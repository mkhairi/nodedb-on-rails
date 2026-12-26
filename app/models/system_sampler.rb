# Samples three host gauges and records them into the `metrics`
# timeseries collection — the write half of the realtime chart demo.
# The `host` column doubles as the series name (sys.* prefix keeps the
# system series apart from manually recorded metrics).
class SystemSampler
  SERIES = {
    "sys.cpu_load" => -> { Sys::CPU.load_avg[0].to_f },
    "sys.mem_mb"   => -> { GetProcessMem.new.mb.round(1) },
    "sys.disk_pct" => lambda {
      s = Sys::Filesystem.stat("/")
      (100.0 * (s.blocks - s.blocks_available) / s.blocks).round(1)
    }
  }.freeze

  def self.sample!
    now = Time.now.utc
    Metric.insert_all!(SERIES.map { |name, gauge| { timestamp: now, host: name, value: gauge.call } })
  end

  # Last `window` of each sys.* series as ApexCharts-ready
  # [epoch_ms, value] pairs, oldest first.
  def self.series(window: 10.minutes)
    rows = Metric.since(Time.now.utc - window).to_a
    SERIES.keys.map do |name|
      data = rows.select { |m| m.host == name }
                 .map { |m| [ (m.ts.to_f * 1000).to_i, m.value.to_f ] }
                 .sort_by(&:first)
      { name: name, data: data }
    end
  end
end

module ValidTimesHelper
  # An effective date (valid-time axis), epoch ms to a plain UTC date.
  def effective_date(ms) = Time.at(0, ms.to_i, :millisecond).utc.strftime("%Y-%m-%d")
end

# A note in the shared rls_notes collection. The app connects as the
# superuser, which bypasses the row policy, so these AR reads see every
# user's rows — the "App" view in the demo, and the home row count.
# Each demo user's own filtered view goes through RlsSession instead.
class RlsNote < ApplicationRecord
  self.table_name  = "rls_notes"
  self.primary_key = "id"

  scope :newest_first, -> { order(created_at: :desc, id: :desc) }
end

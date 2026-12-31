class Article < ApplicationRecord
  self.table_name  = "articles"
  self.primary_key = "id"

  STATUSES = %w[draft review published].freeze

  # The collection DEFAULT covers rows that omit the column. ActiveRecord
  # sends every attribute, so the model sets the default itself.
  attribute :status, :string, default: "draft"

  validates :title, presence: true
  validates :status, inclusion: { in: STATUSES }

  # Shown on the index page and run as written.
  STATUS_COUNTS_SQL = "SELECT status, COUNT(*) AS n FROM articles GROUP BY status ORDER BY status".freeze
  DESCRIBE_SQL      = "DESCRIBE articles".freeze

  def self.status_counts
    connection.select_all(STATUS_COUNTS_SQL).to_h { |row| [ row["status"], row["n"].to_i ] }
  end

  def self.schema_rows
    connection.select_all(DESCRIBE_SQL).to_a
  end

  def self.workflow(status: nil, section: nil, q: nil)
    scope = all
    scope = scope.where("title LIKE ?", "%#{q}%") if q.present?
    scope = scope.where(status: status) if status.present?
    scope = scope.where(section: section) if section.present?
    scope.order(:title, :id)
  end

  before_create { self.id ||= SecureRandom.uuid }
end

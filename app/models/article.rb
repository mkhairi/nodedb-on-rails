class Article < ApplicationRecord
  self.table_name  = "articles"
  self.primary_key = "id"

  validates :title, presence: true

  before_create { self.id ||= SecureRandom.uuid }
end

# KV-engine store for uploaded file bodies. Values are Base64 so the
# binary payload survives the text-only pgwire surface.
class FileBlob < ApplicationRecord
  include NodeDB::KV

  self.table_name  = "file_blobs"
  self.primary_key = :key

  def self.write(id, binary)
    kv_set(id, Base64.strict_encode64(binary))
  end

  # A statement equal to the one behind `read`, for display.
  def self.read_sql(id)
    "SELECT key, value FROM #{table_name} WHERE key = #{connection.quote(id)} LIMIT 1"
  end

  def self.read(id)
    encoded = kv_get(id)
    encoded && Base64.decode64(encoded)
  end
end

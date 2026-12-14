# Field notes on a CRDT collection. The server keeps the collection as one
# Loro CRDT document and records each SQL write as an operation in it.
# Writes are plain ActiveRecord, each keyed by id, and an update sends only
# the column that changed.
#
# On NodeDB build 05905cb68, `crdt_state(collection, id)` returns the state
# of the whole collection: every live id returns the same snapshot, and the
# id only has to exist. A deleted or unknown id raises "not found". The
# snapshot arrives as UTF-8 text with U+FFFD in place of bytes that are not
# valid UTF-8, so its bytesize is a size indicator, not the exact snapshot
# size. A delete does not remove the note's history from the state.
class CrdtNote < ApplicationRecord
  self.table_name  = "crdt_notes"
  self.primary_key = "id"

  FIELDS    = %w[title body].freeze
  TITLE_MAX = 120
  BODY_MAX  = 2_000

  LIST_SQL = "SELECT * FROM crdt_notes".freeze

  validates :title, presence: true, length: { maximum: TITLE_MAX }
  validates :body, length: { maximum: BODY_MAX }

  # Five deterministic notes from a survey crew. Ids start with cn_.
  SAMPLES = [
    { id: "cn_01", title: "North ridge camp",
      body: "Tents pitched at the north ridge. Wind from the west, ground firm." },
    { id: "cn_02", title: "Spring at grid 12",
      body: "Clear water at the spring below grid 12. Flow steady after the rain." },
    { id: "cn_03", title: "Survey marker 7",
      body: "Brass marker 7 found under the cairn. Cap readable, no damage." },
    { id: "cn_04", title: "Track washout",
      body: "The access track is washed out past the second bend. Walk the last kilometre." },
    { id: "cn_05", title: "Radio check",
      body: "Radio contact with base at 18:00 on channel 3. Signal weak in the valley." }
  ].freeze

  class << self
    def state_sql(id, table: table_name)
      "SELECT crdt_state(#{connection.quote(collection_name(table))}, #{connection.quote(id.to_s)})"
    end

    # The collection state, read through one live id.
    def state(id, table: table_name)
      sql = state_sql(id, table: table)
      connection.uncached { connection.select_value(sql) }
    end

    # Bytesize of the state, or nil when the id does not exist.
    def state_size(id, table: table_name)
      state(id, table: table).bytesize
    rescue ActiveRecord::StatementInvalid => e
      raise unless e.message.match?(/not found/i)

      nil
    end

    # The UPDATE an edit of one field sends, with the values inlined for
    # display. ActiveRecord sends the same statement with binds on pgwire.
    def update_sql(id, field, value)
      raise ArgumentError, "unknown field: #{field.inspect}" unless FIELDS.include?(field)

      "UPDATE crdt_notes SET #{field} = #{connection.quote(value.to_s)} WHERE id = #{connection.quote(id.to_s)}"
    end

    # Sets one field of one note. Returns { changed:, before:, after: } with
    # the state size around the write. An unchanged value sends no UPDATE.
    def edit_field!(id, field, value)
      raise ArgumentError, "unknown field: #{field.inspect}" unless FIELDS.include?(field)

      note = find(id)
      before = state_size(note.id)
      return { changed: false, before: before, after: before } if note[field] == value

      note.update!(field => value)
      { changed: true, before: before, after: state_size(note.id) }
    end

    # Every note, read with LIST_SQL, sorted by id.
    def listing
      find_by_sql(LIST_SQL).sort_by { |note| note.id.to_s }
    end

    # Updates each sample in place and creates a missing one. An unchanged
    # sample sends no write, so a re-run leaves the state as it is.
    def seed!
      SAMPLES.each do |attrs|
        note = find_or_initialize_by(id: attrs[:id])
        note.assign_attributes(attrs.except(:id))
        note.save! if note.changed?
      end
    end

    private

    # The name goes into the SQL text, so it is a lowercase identifier.
    def collection_name(name)
      raise ArgumentError, "invalid collection name: #{name.inspect}" unless name.to_s.match?(/\A[a-z][a-z0-9_]*\z/)

      name
    end
  end
end

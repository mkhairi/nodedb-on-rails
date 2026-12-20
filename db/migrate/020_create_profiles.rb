# Schema-graduation demo. profiles starts schemaless; the demo adds a
# typeguard (gradual typing) and later graduates it to document_strict
# with CONVERT COLLECTION. The typeguard and the graduated state are
# runtime, demo-managed (see TypeguardDemo), so this migration creates
# only the initial schemaless collection.
class CreateProfiles < ActiveRecord::Migration[8.0]
  def up
    create_collection :profiles
  end

  def down
    drop_collection :profiles, if_exists: true
  end
end

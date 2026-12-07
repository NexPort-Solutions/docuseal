# frozen_string_literal: true

class CreateQualifiedSigningSessions < ActiveRecord::Migration[8.1]
  def change
    create_table :qualified_signing_sessions do |t|
      t.references :submitter, null: false, index: { unique: true }, foreign_key: { on_delete: :cascade }
      t.string :field_uuid, null: false
      t.string :provider_document_id, null: false
      t.string :draft_sha256, null: false
      t.string :pdf_sha256, null: false
      t.integer :pdf_size, null: false
      t.datetime :expires_at, null: false
      t.timestamps
    end
  end
end

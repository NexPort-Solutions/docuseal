# frozen_string_literal: true

class CreateSmsInvitationDeliveries < ActiveRecord::Migration[8.1]
  def change
    create_table :sms_invitation_deliveries do |t|
      t.references :submitter, null: false, index: false, foreign_key: { on_delete: :cascade }
      t.string :request_key, null: false
      t.integer :attempt, null: false, default: 1
      t.string :status, null: false, default: 'queued'
      t.string :email_status
      t.string :reason
      t.string :phone_fingerprint, null: false
      t.bigint :consented_by_id, null: false
      t.datetime :consented_at, null: false
      t.timestamps
      t.index %i[submitter_id request_key attempt], unique: true, name: :index_sms_invitation_attempts
    end
  end
end

# frozen_string_literal: true

# == Schema Information
#
# Table name: sms_invitation_deliveries
#
#  id                :bigint           not null, primary key
#  attempt           :integer          default(1), not null
#  consented_at      :datetime         not null
#  email_status      :string
#  phone_fingerprint :string           not null
#  reason            :string
#  request_key       :string           not null
#  status            :string           default("queued"), not null
#  created_at        :datetime         not null
#  updated_at        :datetime         not null
#  consented_by_id   :bigint           not null
#  submitter_id      :bigint           not null
#
# Indexes
#
#  index_sms_invitation_attempts  (submitter_id,request_key,attempt) UNIQUE
#
# Foreign Keys
#
#  fk_rails_...  (submitter_id => submitters.id) ON DELETE => cascade
#
class SmsInvitationDelivery < ApplicationRecord
  belongs_to :submitter

  scope :latest_first, -> { order(id: :desc) }

  def claim(column)
    # Claim the queued channel atomically. Sidekiq may run the same job more than once.
    self.class.where(id:, column => 'queued').update_all(column => 'processing', updated_at: Time.current) == 1
  end
end

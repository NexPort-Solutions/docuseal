# frozen_string_literal: true

module SmsInvitations
  PHONE_FORMAT = /\A\+[1-9]\d{6,14}\z/
  REQUEST_KEY_FORMAT = /\A[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}\z/

  module_function

  def simulator_enabled?
    Rails.env.local? && ENV['DOCUSEAL_SMS_PROVIDER'] == 'simulated'
  end

  def enabled?(account)
    simulator_enabled? && !account.archived_at? &&
      account.account_configs.find_by(key: AccountConfig::SMS_INVITATIONS_KEY)&.value == true
  end

  def consent(phone, user)
    {
      'phone_fingerprint' => phone_fingerprint(phone),
      'consented_by_id' => user.id,
      'consented_at' => Time.current.iso8601
    }
  end

  def phone_fingerprint(phone)
    key = Rails.application.key_generator.generate_key('sms invitation recipient', 32)
    OpenSSL::HMAC.hexdigest('SHA256', key, phone.to_s)
  end

  def eligible?(submitter)
    submission = submitter.submission
    return false if submitter.viewer? || submitter.completed_at? || submitter.declined_at?
    return false if submission.completed_at? || submission.archived_at? || submission.expired? ||
                    submitter.template&.archived_at?
    return true unless ordered?(submission)

    Submitters.current_submitter_order?(submitter)
  end

  def ordered?(submission)
    submission.submitters_order_preserved? ||
      submission.template&.preferences&.dig('submitters_order') == 'preserved' ||
      submission.template_submitters.to_a.any? { |item| item['order'].present? } ||
      AccountConfigs.find_for_account(submission.account, AccountConfig::ENFORCE_SIGNING_ORDER_KEY)&.value == true
  end

  def queue_with_email(submitter, consent:, request_key: 'initial', delay: nil)
    delivery = submitter.sms_invitation_deliveries.create_or_find_by!(request_key:, attempt: 1) do |record|
      record.assign_attributes(consent.merge('email_status' => 'queued'))
    end
    enqueue_email(delivery, delay:)
    enqueue_sms(delivery, delay:)
  end

  def retry_failed_sms(delivery)
    next_attempt = delivery.with_lock do
      next unless delivery.status == 'failed'

      delivery.submitter.sms_invitation_deliveries.create_or_find_by!(
        request_key: delivery.request_key, attempt: delivery.attempt + 1
      ) do |record|
        record.assign_attributes(delivery.slice(:phone_fingerprint, :consented_by_id, :consented_at))
      end
    end
    enqueue_sms(next_attempt) if next_attempt
  end

  def enqueue_email(delivery, delay:)
    return unless delivery.email_status == 'queued'

    params = { 'submitter_id' => delivery.submitter_id, 'sms_invitation_delivery_id' => delivery.id }
    SendSubmitterInvitationEmailJob.perform_in(delay || 0, params)
  rescue RedisClient::Error
    delivery.update!(email_status: 'failed') if delivery.claim(:email_status)
  end

  def enqueue_sms(delivery, delay: nil)
    return unless delivery.status == 'queued'

    SendSubmitterInvitationSmsJob.perform_in(delay || 0, delivery.id)
  rescue RedisClient::Error
    delivery.update!(status: 'failed', reason: 'enqueue_failed') if delivery.claim(:status)
  end
end

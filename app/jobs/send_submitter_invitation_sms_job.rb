# frozen_string_literal: true

class SendSubmitterInvitationSmsJob
  include Sidekiq::Job

  sidekiq_options retry: false

  def perform(delivery_id)
    delivery = SmsInvitationDelivery.find_by(id: delivery_id)
    return unless delivery&.claim(:status)

    submitter = delivery.submitter
    reason = unavailable_reason(delivery, submitter)
    if reason
      delivery.update!(status: 'skipped', reason:)
      return
    end

    recipient = submitter.phone
    link = Rails.application.routes.url_helpers.submit_form_url(slug: submitter.slug, **Docuseal.default_url_options)
    message = I18n.t('sms_invitations.message', portal: submitter.account.branded_name, link:,
                                                locale: submitter.account.locale)
    delivery.update!(status: SmsInvitations::SimulatedAcs.deliver(recipient:, message:))
  rescue StandardError
    delivery&.update!(status: 'unknown')
  end

  private

  def unavailable_reason(delivery, submitter)
    return 'disabled' unless SmsInvitations.enabled?(submitter.account)
    return 'ineligible' unless SmsInvitations.eligible?(submitter)
    return 'invalid_phone' unless SmsInvitations::PHONE_FORMAT.match?(submitter.phone.to_s)
    return 'phone_changed' unless delivery.phone_fingerprint == SmsInvitations.phone_fingerprint(submitter.phone)

    nil
  end
end

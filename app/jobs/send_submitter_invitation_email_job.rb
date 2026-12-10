# frozen_string_literal: true

class SendSubmitterInvitationEmailJob
  include Sidekiq::Job

  def perform(params = {})
    submitter = Submitter.find(params['submitter_id'])
    delivery_id = params['sms_invitation_delivery_id']
    if delivery_id
      delivery = submitter.sms_invitation_deliveries.find_by(id: delivery_id)
      return unless delivery&.claim(:email_status)
    end

    sent = send_email(submitter)
    delivery&.update!(email_status: sent ? 'sent' : 'skipped')
  rescue StandardError
    delivery&.update!(email_status: 'failed')
    raise
  end

  private

  def send_email(submitter)
    return if submitter.completed_at?
    return if submitter.declined_at?
    return if submitter.submission.archived_at?
    return if submitter.submission.expired?
    return if submitter.template&.archived_at?
    return if submitter.submission.source == 'invite' && !Accounts.can_send_emails?(submitter.account, on_events: true)

    unless Accounts.can_send_invitation_emails?(submitter.account)
      Rollbar.warning("Skip email: #{submitter.account.id}") if defined?(Rollbar)

      return
    end

    mail =
      if submitter.viewer?
        SubmitterMailer.invitation_view_email(submitter)
      else
        SubmitterMailer.invitation_email(submitter)
      end

    Submitters::ValidateSending.call(submitter, mail)

    mail.deliver_now!

    SubmissionEvent.create!(submitter:, event_type: 'send_email')

    submitter.sent_at ||= Time.current
    submitter.save!
    true
  end
end

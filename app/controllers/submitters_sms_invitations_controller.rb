# frozen_string_literal: true

class SubmittersSmsInvitationsController < ApplicationController
  before_action :load_submitter
  before_action :require_sms

  def create
    unless @submitter.email.present? && Accounts.can_send_emails?(current_account)
      return redirect_to submission_path(@submitter.submission), alert: I18n.t('sms_invitations.unavailable')
    end

    unless params[:sms_consent] == '1' && params[:request_key].is_a?(String) &&
           SmsInvitations::REQUEST_KEY_FORMAT.match?(params[:request_key])
      return redirect_to submission_path(@submitter.submission), alert: I18n.t('sms_invitations.consent_required')
    end

    SmsInvitations.queue_with_email(@submitter, request_key: params[:request_key],
                                                consent: SmsInvitations.consent(@submitter.phone, current_user))
    redirect_to submission_path(@submitter.submission), notice: I18n.t('sms_invitations.request_recorded')
  end

  def retry
    delivery = @submitter.sms_invitation_deliveries.latest_first.first
    raise ActiveRecord::RecordNotFound unless delivery && delivery.id.to_s == params[:delivery_id]

    SmsInvitations.retry_failed_sms(delivery)
    redirect_to submission_path(@submitter.submission)
  end

  private

  def load_submitter
    @submitter = current_account.submitters.find_by!(slug: params[:submitter_slug])
    authorize! :update, @submitter
  end

  def require_sms
    return if SmsInvitations.enabled?(current_account) && SmsInvitations.eligible?(@submitter)

    redirect_to submission_path(@submitter.submission), alert: I18n.t('sms_invitations.unavailable')
  end
end

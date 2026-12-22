# frozen_string_literal: true

class RevealAccessTokenController < ApplicationController
  rate_limit to: 4, within: 1.minute, only: %i[create], by: -> { current_user.id }, with: lambda {
    Rollbar.error('Rate limit api key') if defined?(Rollbar)

    render turbo_stream: turbo_stream.replace(:modal, template: 'reveal_access_token/show',
                                                      locals: { error_message: I18n.t(:too_many_attempts) }),
           status: :unprocessable_content
  }

  def show
    authorize!(:manage, current_user.access_token)
  end

  def create
    access_token = current_user.access_token
    authorize!(:manage, access_token)

    return render_reveal_error('wrong_password') unless current_user.valid_password?(params[:password])

    token = access_token.readable_token
    return render_reveal_error('api_token_unreadable') if token.blank?

    render turbo_stream: turbo_stream.replace(:access_token_container,
                                              partial: 'reveal_access_token/access_token',
                                              locals: { token: })
  end

  private

  def render_reveal_error(message)
    render turbo_stream: turbo_stream.replace(:modal, template: 'reveal_access_token/show',
                                                      locals: { error_message: I18n.t(message) }),
           status: :unprocessable_content
  end
end

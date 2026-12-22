# frozen_string_literal: true

class ApiSettingsController < ApplicationController
  def index
    access_token = current_user.access_token
    authorize!(:read, access_token)

    @api_token = access_token.readable_token
  end

  def create
    access_token = current_user.access_token
    authorize!(:manage, access_token)

    access_token.rotate!

    redirect_back(fallback_location: settings_api_index_path, notice: I18n.t('api_token_has_been_updated'))
  end
end

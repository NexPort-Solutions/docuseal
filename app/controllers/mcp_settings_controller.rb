# frozen_string_literal: true

class McpSettingsController < ApplicationController
  before_action :authorize_token_owner!
  before_action :require_mcp_enabled!, only: %i[new create]

  def index
    @mcp_tokens = current_user.mcp_tokens.active.order(id: :desc)
  end

  def new
    @mcp_token = current_user.mcp_tokens.build
  end

  def create
    @mcp_token = current_user.mcp_tokens.build(mcp_token_params)

    if @mcp_token.save
      response.headers['Cache-Control'] = 'no-store'
      @new_token = @mcp_token.token
      @mcp_tokens = current_user.mcp_tokens.active.order(id: :desc)
      render :index, status: :created
    else
      render turbo_stream: turbo_stream.replace(:modal, template: 'mcp_settings/new'), status: :unprocessable_content
    end
  end

  def destroy
    current_user.mcp_tokens.active.find(params[:id]).update!(archived_at: Time.current)

    redirect_to settings_mcp_index_path, notice: I18n.t('mcp_token_has_been_removed'), status: :see_other
  end

  private

  def authorize_token_owner!
    authorize!(:manage, :mcp)

    raise CanCan::AccessDenied if current_user != true_user || Docuseal.demo?
  end

  def require_mcp_enabled!
    account = current_user.account
    return if McpToken.enabled? && current_user.can_access_account?(account) && !account.archived_at?

    redirect_to settings_mcp_index_path, alert: I18n.t('mcp_token_creation_unavailable'), status: :see_other
  end

  def mcp_token_params
    params.require(:mcp_token).permit(:name)
  end
end

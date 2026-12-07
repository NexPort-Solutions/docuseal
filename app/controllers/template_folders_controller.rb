# frozen_string_literal: true

class TemplateFoldersController < ApplicationController
  before_action :select_requested_account!, only: %i[new create]

  load_and_authorize_resource :template_folder, except: %i[new create]

  helper_method :selected_order

  TEMPLATES_PER_PAGE = 12
  FOLDERS_PER_PAGE = 18

  def show
    content_scope = ContentPermissions::Scope.new(current_user, account: current_account)
    readable_templates = current_account.templates.where(id: content_scope.readable_template_ids).active

    @templates = readable_templates
                 .where(folder: [@template_folder, *(params[:q].present? ? @template_folder.subfolders : [])])
                 .preload(:author, :content_accesses, folder: :content_accesses)

    @template_folders = find_subfolders(content_scope)

    if @templates.exists?
      @templates = Templates.search(current_user, current_account, @templates, params[:q])
      @templates = Templates::Order.call(@templates, current_account:, order: selected_order)

      limit = templates_page_size

      @pagy, @templates = pagy_auto(@templates.select_for_list, limit:)

      if params[:q].present? && @templates.blank?
        @related_submissions_pagy, @related_submissions = load_related_submissions(@template_folder)
      end
    else
      @pagy, @template_folders = pagy(@template_folders, limit: FOLDERS_PER_PAGE)

      @templates = @templates.none
    end
  end

  def new
    @parent_folder = parent_folder
    authorize_folder_create!(@parent_folder)
    @template_folder = current_account.template_folders.new(parent_folder: @parent_folder)
  end

  def edit; end

  def create
    @parent_folder = parent_folder
    authorize_folder_create!(@parent_folder)

    @template_folder = current_account.template_folders
                                      .create_with(author: current_user)
                                      .find_or_create_by(template_folder_params.merge(parent_folder: @parent_folder))

    if @template_folder.persisted?
      redirect_to(@parent_folder ? folder_path(@parent_folder) : templates_path,
                  notice: I18n.t('folder_has_been_created', default: 'Folder has been created.'))
    else
      render :new, status: :unprocessable_content
    end
  end

  def update
    if @template_folder != current_account.default_template_folder &&
       @template_folder.update(template_folder_params)
      redirect_to folder_path(@template_folder), notice: I18n.t('folder_name_has_been_updated')
    else
      redirect_to folder_path(@template_folder), alert: I18n.t('unable_to_rename_folder')
    end
  end

  def destroy
    if @template_folder.default?
      redirect_to folder_path(@template_folder), alert: I18n.t('default_folder_cannot_be_deleted')
    elsif @template_folder.deletable?
      redirect_path = @template_folder.parent_folder ? folder_path(@template_folder.parent_folder) : templates_path

      @template_folder.destroy!

      redirect_to redirect_path, notice: I18n.t('folder_has_been_deleted')
    else
      redirect_to folder_path(@template_folder), alert: I18n.t('folder_must_be_empty_before_deleting')
    end
  end

  private

  def find_subfolders(content_scope)
    folders = current_account.template_folders.where(id: content_scope.readable_folder_ids,
                                                     parent_folder: @template_folder)
    folders = TemplateFolders.search(folders, params[:q])
    TemplateFolders.sort(folders, current_account:, order: selected_order)
  end

  def templates_page_size
    return TEMPLATES_PER_PAGE if @template_folders.size < 4

    @template_folders.size < 7 ? 9 : 6
  end

  def selected_order
    @selected_order ||=
      if can?(:manage, :countless)
        'created_at'
      else
        cookies.permanent[:dashboard_templates_order].presence || 'created_at'
      end
  end

  def template_folder_params
    params.require(:template_folder).permit(:name)
  end

  def parent_folder
    return if params[:parent_folder_id].blank?

    current_account.template_folders.find(params[:parent_folder_id])
  end

  def select_requested_account!
    account_id = params[:account_id].presence || params.dig(:template_folder, :account_id).presence

    return if account_id.blank?

    account = accessible_accounts.find(account_id)

    select_current_account!(account) if current_account != account
  end

  def authorize_folder_create!(parent_folder)
    authorization_folder = parent_folder || current_account.default_template_folder

    authorize!(:create, Template)

    raise CanCan::AccessDenied unless can_create_template_in_folder?(authorization_folder)
  end

  def load_related_submissions(template_folder)
    related_submissions =
      Submission.accessible_by(current_ability)
                .where(archived_at: nil)
                .where(template_id: current_account.templates.active
                                                   .where(folder: [template_folder, *template_folder.subfolders])
                                                   .select(:id))
                .preload(:template_accesses, :created_by_user,
                         template: :author,
                         submitters: :start_form_submission_events)

    related_submissions = Submissions.search(current_user, current_account, related_submissions, params[:q])
                                     .order(id: :desc)

    pagy_auto(related_submissions.select_for_list, limit: 5)
  end
end

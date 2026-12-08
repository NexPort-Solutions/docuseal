# frozen_string_literal: true

class Ability
  include CanCan::Ability

  def initialize(user, current_account: nil)
    return unless user

    if user.platform_admin?
      can :manage, :all
      can :read, :admin_console
      can :manage, :tenants
      can :manage, :reply_to
      can :manage, :personalization_advanced
      can :manage, :saml_sso

      return
    end

    can :manage, User, id: user.id
    can :manage, EncryptedUserConfig, user_id: user.id
    can :manage, UserConfig, user_id: user.id
    can :manage, AccessToken, user_id: user.id
    can :manage, McpToken, user_id: user.id
    can :manage, :mcp

    return unless current_account && user.can_access_account?(current_account)

    content_scope = ContentPermissions::Scope.new(user, account: current_account)
    grant_read_access(current_account, content_scope)
    grant_contributor_access(current_account, content_scope) if user.contributor_for?(current_account)
    grant_account_admin_access(current_account) if user.account_admin_for?(current_account)
  end

  private

  def grant_read_access(current_account, content_scope)
    readable_template_ids = normalize_ids(content_scope.readable_template_ids)
    readable_submission_template_ids = normalize_ids(content_scope.readable_submission_template_ids)

    can :read, Account, id: current_account.id
    can :read, Template, id: readable_template_ids
    can :read, Template do |template|
      readable_template_ids.include?(template.id) &&
        Abilities::TemplateConditions.entity(template, account: current_account, ability: 'read')
    end
    can :read_shared, Template do |template|
      Templates.shared(content_scope.user, current_account).exists?(id: template.id)
    end

    readable_folder_ids = normalize_ids(content_scope.readable_folder_ids)

    can :read, TemplateFolder, id: readable_folder_ids
    can :read, Submission, template_id: readable_submission_template_ids
    can :read, Submitter, submission: { template_id: readable_submission_template_ids }

    return unless content_scope.can_view_untemplated_submissions?

    can :read, Submission, account_id: current_account.id, template_id: nil
    can :read, Submitter, account_id: current_account.id, submission: { template_id: nil }
  end

  def grant_contributor_access(current_account, content_scope)
    editable_template_ids = normalize_ids(content_scope.editable_template_ids)
    admin_template_ids = normalize_ids(content_scope.admin_template_ids)
    admin_submission_template_ids = normalize_ids(content_scope.admin_submission_template_ids)

    can :update, Template, id: editable_template_ids
    can :update, Template do |template|
      editable_template_ids.include?(template.id) &&
        Abilities::TemplateConditions.entity(template, account: current_account, ability: 'manage')
    end
    can :destroy, Template, id: admin_template_ids
    can :destroy, Template do |template|
      admin_template_ids.include?(template.id) &&
        Abilities::TemplateConditions.entity(template, account: current_account, ability: 'manage')
    end

    can :manage, :template_create if content_scope.creatable_folder_ids.present?
    can :create, Template if content_scope.creatable_folder_ids.present?
    manageable_folder_ids = normalize_ids(content_scope.manageable_folder_ids)

    can :manage, TemplateFolder, id: manageable_folder_ids
    can :manage_permissions, Template, id: admin_template_ids
    can :manage_permissions, TemplateFolder, id: manageable_folder_ids
    can :manage, TemplateSharing, template_id: admin_template_ids
    can %i[update destroy], Submission, template_id: admin_submission_template_ids
    can :manage, Submitter, submission: { template_id: admin_submission_template_ids }

    if content_scope.can_manage_untemplated_submissions?
      can %i[update destroy], Submission, account_id: current_account.id, template_id: nil
      can :manage, Submitter, account_id: current_account.id, submission: { template_id: nil }
    end
    can :manage, WebhookUrl, account_id: current_account.id
  end

  def grant_account_admin_access(current_account)
    can :manage_members, Account, id: current_account.id
    can :manage, Account, id: current_account.id
    can :manage, EncryptedConfig, account_id: current_account.id
    can :manage, AccountConfig, account_id: current_account.id
  end

  def normalize_ids(scope_or_records)
    if scope_or_records.is_a?(ActiveRecord::Relation)
      scope_or_records.pluck(:id)
    else
      Array(scope_or_records).map { |entry| entry.respond_to?(:id) ? entry.id : entry }
    end
  end
end

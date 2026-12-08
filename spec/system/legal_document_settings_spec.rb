# frozen_string_literal: true

RSpec.describe 'Legal document settings', :js do
  { 'privacy_policy' => 'Privacy Policy', 'terms_of_use' => 'Terms of Use' }.each do |key, title|
    it "saves formatted #{title} from Application Settings" do
      # Arrange
      operator = create(:user, role: User::PLATFORM_ADMIN_ROLE)
      sign_in(operator)
      visit admin_application_settings_path
      section = "section##{key}"

      # Initial Assert
      expect(GlobalConfig.exists?(key:)).to be(false)
      expect(page).to have_css("#{section} textarea", visible: :hidden)

      # Act
      within(section) do
        find('button[aria-label="Bold"]').click
        page.driver.browser.keyboard.type('Approved document text')
        click_button "Save #{title}"
      end

      # Assert
      expect(page).to have_text(I18n.t('changes_have_been_saved'))
      expect(GlobalConfig.find_by!(key:).value).to include('<strong>Approved document text</strong>')
      visit public_send("#{key}_path")
      expect(page).to have_css('article strong', text: 'Approved document text')
    end
  end

  it 'keeps a relative policy link when saved from the toolbar' do
    # Arrange
    sign_in(create(:user, role: User::PLATFORM_ADMIN_ROLE))
    visit admin_application_settings_path
    section = 'section#terms_of_use'

    # Initial Assert
    expect(page).to have_css("#{section} textarea", visible: :hidden)
    expect(GlobalConfig.exists?(key: GlobalConfig::TERMS_OF_USE_KEY)).to be(false)

    # Act
    within(section) do
      page.execute_script(<<~JS)
        document.querySelector('#terms_of_use [data-target="html-editor.editorElement"]')
          .shadowRoot.querySelector('[contenteditable]').focus()
      JS
      page.driver.browser.keyboard.type('Privacy details')
      page.execute_script(<<~JS)
        const shadow = document.querySelector('#terms_of_use [data-target="html-editor.editorElement"]').shadowRoot
        const range = document.createRange()
        range.selectNodeContents(shadow.querySelector('[contenteditable] p'))
        const selection = shadow.getSelection()
        selection.removeAllRanges()
        selection.addRange(range)
      JS
      find('button[aria-label="Link"]').click
      find('input[aria-label="Link address"]').set('/privacy-policy')
      find('button[data-role="link-save"]').click
      click_button 'Save Terms of Use'
    end

    # Assert
    visit terms_of_use_path
    expect(page).to have_link('Privacy details', href: '/privacy-policy')
  end

  it 'keeps an oversized draft in the editor for correction' do
    # Arrange
    sign_in(create(:user, role: User::PLATFORM_ADMIN_ROLE))
    visit admin_application_settings_path
    field = '#privacy_policy_body'

    # Initial Assert
    expect(page).to have_css(field, visible: :hidden)
    expect(GlobalConfig.exists?(key: GlobalConfig::PRIVACY_POLICY_KEY)).to be(false)

    # Act
    page.execute_script('document.querySelector(arguments[0]).value = "a".repeat(arguments[1])',
                        field, LegalDocuments::MAX_BYTES + 1)
    click_button 'Save Privacy Policy'

    # Assert
    expect(page).to have_text(I18n.t('legal_documents.too_large'))
    expect(page.evaluate_script('document.querySelector(arguments[0]).value.length', field))
      .to eq(LegalDocuments::MAX_BYTES + 1)
    expect(GlobalConfig.exists?(key: GlobalConfig::PRIVACY_POLICY_KEY)).to be(false)
  end

  it 'saves a list without replacing the other document’s drafts' do
    # Arrange
    sign_in(create(:user, role: User::PLATFORM_ADMIN_ROLE))
    visit admin_application_settings_path
    expect(page).to have_css('#terms_of_use_body', visible: :hidden)
    expect(page).to have_css('#privacy_policy_body', visible: :hidden)

    # Initial Assert
    expect(GlobalConfig.where(key: LegalDocuments::KEYS)).to be_empty

    # Act
    within('#terms_of_use') do
      click_button 'Section heading'
      page.driver.browser.keyboard.type('My terms draft')
    end
    within('#privacy_policy') do
      click_button 'Bulleted list'
      page.driver.browser.keyboard.type('First clause', :enter, 'Second clause', :enter, :enter, 'After the list')
      click_button 'Save Privacy Policy'
      expect(page).to have_text(I18n.t('changes_have_been_saved'))
    end

    # Assert
    expect(page.evaluate_script('document.querySelector("#terms_of_use_body").value')).to eq('<h2>My terms draft</h2>')
    expect(GlobalConfig.exists?(key: GlobalConfig::TERMS_OF_USE_KEY)).to be(false)
    expect(GlobalConfig.find_by!(key: GlobalConfig::PRIVACY_POLICY_KEY).value)
      .to eq('<ul><li><p>First clause</p></li><li><p>Second clause</p></li></ul><p>After the list</p>')
    visit privacy_policy_path
    expect(page).to have_css('article ul li:nth-child(1)', exact_text: 'First clause')
    expect(page).to have_css('article ul li:nth-child(2)', exact_text: 'Second clause')
    expect(page).to have_css('article > p', exact_text: 'After the list')
  end
end

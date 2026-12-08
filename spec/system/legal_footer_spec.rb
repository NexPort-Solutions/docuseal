# frozen_string_literal: true

RSpec.describe 'Legal footer during signing', :js do
  it 'opens the footer destinations by keyboard and keeps the signing fields' do
    # Arrange
    author = create(:user)
    template = create(:template, author:, account: author.account, shared_link: true, only_field_types: ['signature'])
    template.update!(fields: [template.fields.first.deep_merge('preferences' => { 'format' => 'typed' })])
    page.current_window.resize_to(320, 800)
    visit start_form_path(slug: template.slug)
    fill_in 'Email', with: 'signer@example.test'
    click_button 'Start'
    signing_control = find('#signature_text_input, #expand_form_button', match: :first)
    signing_control.click if signing_control[:id] == 'expand_form_button'
    fill_in 'signature_text_input', with: 'Partial entry'
    signing_path = page.current_path

    # Initial Assert
    expect(page).to have_field('signature_text_input', with: 'Partial entry')
    expect(page.evaluate_script('window.innerWidth')).to eq(320)
    expect(page.evaluate_script('document.querySelector("footer").scrollWidth')).to be <= 320

    # Act
    [privacy_policy_path, terms_of_use_path, about_path].each do |path|
      link = find("footer a[href='#{path}']")
      page.execute_script(<<~JS, link)
        arguments[0].scrollIntoView({ block: 'center', behavior: 'instant' })
        arguments[0].focus()
      JS
      expect(page.evaluate_script(<<~JS, link)).to be(true)
        (() => {
          const link = arguments[0]
          const box = link.getBoundingClientRect()
          const hit = document.elementFromPoint(box.x + box.width / 2, box.y + box.height / 2)
          return document.activeElement === link && link.contains(hit)
        })()
      JS
      legal_window = window_opened_by { page.driver.browser.keyboard.type(:enter) }

      # Assert
      within_window(legal_window) do
        expect(page).to have_current_path(path)
        expect(page).to have_css('main h1')
      end
      legal_window.close
    end

    expect(page).to have_current_path(signing_path)
    expect(page).to have_field('signature_text_input', with: 'Partial entry')
  end
end

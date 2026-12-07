<template>
  <label class="label text-xl sm:text-2xl py-0 mb-2 sm:mb-3.5 field-name-label">
    <MarkdownContent
      v-if="field.title"
      :string="field.title"
    />
    <template v-else>{{ field.name || t('identity_verification') }}</template>
  </label>
  <div
    v-if="field.description"
    dir="auto"
    class="mb-4 px-1 field-description-text"
  >
    <MarkdownContent :string="field.description" />
  </div>
  <div
    v-if="isRequiredFieldEmpty"
    class="px-1 field-description-text"
  >
    {{ t('complete_all_required_fields_to_proceed_with_identity_verification') }}
  </div>
  <div
    v-else
    class="space-y-3"
  >
    <p
      v-if="errorMessage"
      role="alert"
    >
      {{ errorMessage }}
    </p>
    <template v-if="signingUrl">
      <a
        :href="signingUrl"
        target="_blank"
        rel="noopener noreferrer"
        class="white-button w-full"
      >
        Sign with eID Easy (opens in a new tab)
      </a>
      <button
        type="button"
        class="base-button w-full"
        :disabled="isLoading"
        @click="finish"
      >
        Check signature
      </button>
    </template>
    <button
      v-else
      type="button"
      class="base-button w-full"
      :disabled="isLoading"
      @click="start"
    >
      Prepare electronic signing
    </button>
  </div>
</template>

<script>
import MarkdownContent from './markdown_content'

export default {
  name: 'VerificationStep',
  components: { MarkdownContent },
  inject: ['baseUrl', 't'],
  props: {
    field: {
      type: Object,
      required: true
    },
    emptyValueRequiredStep: {
      type: Object,
      default: null
    },
    submitterSlug: {
      type: String,
      required: true
    },
    authenticityToken: {
      type: String,
      required: true
    },
    fetchOptions: {
      type: Object,
      default: () => ({})
    }
  },
  data () {
    return {
      signingUrl: '',
      isLoading: false,
      errorMessage: ''
    }
  },
  computed: {
    isRequiredFieldEmpty () {
      return this.emptyValueRequiredStep && this.emptyValueRequiredStep[0] !== this.field
    }
  },
  methods: {
    start () {
      return this.request('PUT', `/${encodeURIComponent(this.field.uuid)}`, (result) => {
        this.signingUrl = result.signing_url
      })
    },
    finish () {
      return this.request('POST', '', (result) => {
        window.location.assign(result.completed_path)
      })
    },
    async request (method, suffix, onSuccess) {
      this.isLoading = true
      this.errorMessage = ''

      try {
        const response = await fetch(this.baseUrl + '/api/identity_verification' + suffix, {
          ...this.fetchOptions,
          method,
          headers: {
            ...this.fetchOptions.headers,
            'Content-Type': 'application/json',
            'X-CSRF-Token': this.authenticityToken
          },
          body: JSON.stringify({
            submitter_slug: this.submitterSlug,
            field_uuid: this.field.uuid,
            timezone: Intl.DateTimeFormat().resolvedOptions().timeZone
          })
        })
        const result = await response.json()

        if (!response.ok) {
          if (response.status === 422) this.signingUrl = ''
          this.errorMessage = result.error
          return
        }

        onSuccess(result)
      } catch {
        this.errorMessage = 'Electronic signing could not be reached. Try again.'
      } finally {
        this.isLoading = false
      }
    }
  }
}
</script>

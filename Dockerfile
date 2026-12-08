FROM node:22-alpine3.23@sha256:6868d4695b947ee120bffaa463fecd68cde370d7bfec92955e7c8ac576b4f475 AS node-toolchain

FROM ruby:4.0.10-alpine3.23@sha256:98c61bdf3fb06b4a50271f080052578650ad164b51ca1323aa1dd3ccf5686297 AS ruby-base

# Apply Alpine security fixes newer than the pinned Ruby base image.
RUN apk add --no-cache --upgrade \
    'busybox>=1.37.0-r31' \
    'busybox-binsh>=1.37.0-r31' \
    'ssl_client>=1.37.0-r31' \
    'libcrypto3>=3.5.10-r0' \
    'libssl3>=3.5.10-r0'

FROM ruby-base AS download

WORKDIR /fonts

COPY ./bin/download-pdfium /usr/local/bin/download-pdfium

RUN apk --no-cache add fontforge wget unzip && \
    wget https://github.com/satbyy/go-noto-universal/releases/download/v7.0/GoNotoKurrent-Regular.ttf && \
    wget https://github.com/satbyy/go-noto-universal/releases/download/v7.0/GoNotoKurrent-Bold.ttf && \
    wget https://github.com/impallari/DancingScript/raw/master/fonts/DancingScript-Regular.otf && \
    wget https://cdn.jsdelivr.net/gh/notofonts/notofonts.github.io/fonts/NotoSansSymbols2/hinted/ttf/NotoSansSymbols2-Regular.ttf && \
    wget https://github.com/Maxattax97/gnu-freefont/raw/master/ttf/FreeSans.ttf && \
    wget https://github.com/impallari/DancingScript/raw/master/OFL.txt && \
    wget https://raw.githubusercontent.com/notofonts/noto-fonts/refs/heads/main/LICENSE && \
    wget -O /model.onnx "https://github.com/docusealco/fields-detection/releases/download/2.0.0/model_704_int8.onnx" && \
    sh /usr/local/bin/download-pdfium /pdfium-linux

RUN fontforge -lang=py -c 'font1 = fontforge.open("FreeSans.ttf"); font2 = fontforge.open("NotoSansSymbols2-Regular.ttf"); font1.mergeFonts(font2); font1.generate("FreeSans.ttf")'

FROM ruby-base AS runtime-gems

ENV RAILS_ENV=production
ENV BUNDLE_WITHOUT="development:test"
ENV BUNDLE_FROZEN=true
ENV LD_PRELOAD=/lib/libgcompat.so.0
ENV OPENSSL_CONF=/etc/openssl_legacy.cnf
ENV VIPS_MAX_COORD=15000

WORKDIR /app

RUN apk add --no-cache sqlite-dev libpq-dev vips-dev yaml-dev redis libheif vips-heif gcompat ttf-freefont onnxruntime leptonica fontconfig && mkdir /fonts && rm /usr/share/fonts/freefont/FreeSans.otf

RUN addgroup -g 2000 docuseal && adduser -u 2000 -G docuseal -s /bin/sh -D -h /home/docuseal docuseal

RUN echo $'.include = /etc/ssl/openssl.cnf\n\
\n\
[provider_sect]\n\
default = default_sect\n\
legacy = legacy_sect\n\
\n\
[default_sect]\n\
activate = 1\n\
\n\
[legacy_sect]\n\
activate = 1' >> /etc/openssl_legacy.cnf

COPY --chown=docuseal:docuseal ./Gemfile ./Gemfile.lock ./

RUN apk add --no-cache build-base git && bundle install && apk del --no-cache build-base git && rm -rf ~/.bundle /usr/local/bundle/cache && ruby -e "puts Dir['/usr/local/bundle/**/{spec,rdoc,resources/shared,resources/collation,resources/locales}']" | xargs rm -rf && ln -sf /usr/lib/libonnxruntime.so.1 $(ruby -e "print Dir[Gem::Specification.find_by_name('onnxruntime').gem_dir + '/vendor/*.so'].first")

FROM runtime-gems AS node-build

COPY --from=node-toolchain /usr/local/bin/node /usr/local/bin/node
COPY --from=node-toolchain /opt/yarn-v1.22.22 /opt/yarn-v1.22.22

RUN ln -s /opt/yarn-v1.22.22/bin/yarn /usr/local/bin/yarn && \
    apk add --no-cache git build-base

FROM node-build AS webpack

ENV NODE_ENV=production

COPY ./package.json ./yarn.lock ./

RUN test "yarn@$(yarn --version)" = "$(node -p 'require("./package.json").packageManager')" && \
    yarn install --frozen-lockfile --network-timeout 1000000

COPY ./bin/shakapacker ./bin/shakapacker
COPY ./config/webpack ./config/webpack
COPY ./config/shakapacker.yml ./config/shakapacker.yml
COPY ./postcss.config.js ./postcss.config.js
COPY ./tailwind.config.js ./tailwind.config.js
COPY ./tailwind.form.config.js ./tailwind.form.config.js
COPY ./tailwind.dynamic.config.js ./tailwind.dynamic.config.js
COPY ./tailwind.application.config.js ./tailwind.application.config.js
COPY ./app/javascript ./app/javascript
COPY ./app/views ./app/views

RUN ruby ./bin/shakapacker

FROM node-build AS test

ENV RAILS_ENV=test
ENV NODE_ENV=test
ENV BUNDLE_WITHOUT=""
ENV BROWSER_PATH=/usr/bin/chromium

RUN apk add --no-cache chromium && bundle install --jobs 4 --retry 4

COPY ./package.json ./yarn.lock ./
RUN yarn install --frozen-lockfile --network-timeout 1000000

COPY . .
COPY --from=download /pdfium-linux/lib/libpdfium.so /usr/lib/libpdfium.so
COPY --from=download /fonts/GoNotoKurrent-Regular.ttf /fonts/GoNotoKurrent-Bold.ttf /fonts/DancingScript-Regular.otf /fonts/
COPY --from=download /model.onnx /app/tmp/model.onnx

FROM runtime-gems AS app

COPY --chown=docuseal:docuseal ./bin ./bin
COPY --chown=docuseal:docuseal ./app ./app
COPY --chown=docuseal:docuseal ./config ./config
COPY --chown=docuseal:docuseal ./db/migrate ./db/migrate
COPY --chown=docuseal:docuseal ./log ./log
COPY --chown=docuseal:docuseal ./lib ./lib
COPY --chown=docuseal:docuseal ./public ./public
COPY --chown=docuseal:docuseal ./tmp ./tmp
COPY --chown=docuseal:docuseal LICENSE LICENSE_ADDITIONAL_TERMS README.md Rakefile config.ru .version ./
COPY --chown=docuseal:docuseal .version ./public/version

COPY --chown=docuseal:docuseal --from=download /fonts/GoNotoKurrent-Regular.ttf /fonts/GoNotoKurrent-Bold.ttf /fonts/DancingScript-Regular.otf /fonts/OFL.txt /fonts/LICENSE /fonts/
COPY --from=download /fonts/FreeSans.ttf /usr/share/fonts/freefont
COPY --from=download /pdfium-linux/lib/libpdfium.so /usr/lib/libpdfium.so
COPY --from=download /pdfium-linux/LICENSE /usr/lib/libpdfium-LICENSE.txt
COPY --from=download /pdfium-linux/licenses/ /usr/lib/libpdfium-licenses/
COPY --chown=docuseal:docuseal --from=download /model.onnx /app/tmp/model.onnx
COPY --chown=docuseal:docuseal --from=webpack /app/public/packs ./public/packs

ARG DOCUSEAL_BUILD_REVISION
RUN printf '%s\n' "$DOCUSEAL_BUILD_REVISION" > .build_revision

RUN chmod +x ./bin/* && \
    mkdir -p /app/tmp/cache && \
    ln -s /fonts /app/public/fonts && \
    mkdir -p /usr/share/fonts/noto && \
    ln -s /fonts/GoNotoKurrent-Regular.ttf /fonts/GoNotoKurrent-Bold.ttf /usr/share/fonts/noto/ && \
    fc-cache -f && \
    bundle exec bootsnap precompile -j 1 --gemfile app/ lib/ && \
    chown -R docuseal:docuseal /app/tmp/cache && \
    mkdir -p /data/docuseal && \
    chown -R docuseal:docuseal /data/docuseal

WORKDIR /data/docuseal
ENV HOME=/home/docuseal
ENV WORKDIR=/data/docuseal

EXPOSE 3000
USER docuseal
CMD ["/app/bin/bundle", "exec", "puma", "-C", "/app/config/puma.rb", "--dir", "/app"]

ARG DISTRIB_CODENAME="trixie"
FROM debian:${DISTRIB_CODENAME}-slim AS build
SHELL ["/bin/bash", "-c", "-o", "pipefail"]
ENV NGINX_GPGKEY_PATH=/usr/share/keyrings/nginx-archive-keyring.gpg
ENV DEBIAN_FRONTEND=noninteractive
ENV CFLAGS="-s -O3 -march=x86-64-v3 -mpclmul -maes -mtune=generic -pipe -fno-plt -fhardened -fstrict-flex-arrays=3 -Wl,-z,noexecstack -Wl,--as-needed -Wl,--no-copy-dt-needed-entries -Wl,-z,relro -Wl,-z,now -fPIC -fno-delete-null-pointer-checks -fno-strict-overflow -fno-strict-aliasing"
ENV CXXFLAGS="${CFLAGS}"
ENV NGINX_REPO="https://nginx.org/packages/debian/"
RUN         apt-get update && apt-get install --no-install-recommends -y ca-certificates gnupg curl \
            && curl --silent --fail https://nginx.org/keys/nginx_signing.key | gpg --dearmor | tee $NGINX_GPGKEY_PATH >/dev/null
ARG DISTRIB_CODENAME
ARG NTMPDIR=/tmp/custom-build
RUN         echo "deb [signed-by=$NGINX_GPGKEY_PATH] $NGINX_REPO $DISTRIB_CODENAME nginx" > /etc/apt/sources.list.d/nginx.list \
            && echo "deb-src [signed-by=$NGINX_GPGKEY_PATH] $NGINX_REPO $DISTRIB_CODENAME nginx" >> /etc/apt/sources.list.d/nginx.list \
            && mkdir -p "$NTMPDIR" && chmod 777 "${NTMPDIR}" \
            && apt-get update \
            && apt-get build-dep -y nginx \
            && apt-get install -y --no-install-recommends git bison build-essential ca-certificates curl dh-autoreconf doxygen flex gawk \
                               git iputils-ping libcurl4-openssl-dev libexpat1-dev libgeoip-dev liblmdb-dev libssl-dev libtool libxml2 \
                               libxml2-dev libyajl-dev locales liblua5.4-dev pkg-config wget zlib1g-dev libxslt-dev libgd-dev libpcre2-dev \
                               libfuzzy-dev libluajit-5.1-dev luajit lua-zlib
ARG MS_VERS
WORKDIR $NTMPDIR
RUN         git clone --depth=1  -c advice.detachedHead=false --single-branch --branch "$MS_VERS" https://github.com/owasp-modsecurity/ModSecurity && cd ModSecurity \
            && git submodule init && git submodule update --init --recursive \
            && ./build.sh && ./configure --with-pcre2 --with-ssdeep --with-lmdb --with-libxml \
                                         --disable-examples --enable-static=no \
            && sed -i -e 's/ -shared / -Wl,-O1,--as-needed,--strip-all\0/g' libtool \
            && make -j"$(nproc)" && make install
ARG SET_MISC_VERS
ARG NDK_VERS
ARG ECHO_VERS
ARG HEADER_VERS
ARG LUA_VERS
ARG RESTY_CORE_VERS
ARG RESTY_LRU_VERS
RUN         git clone --depth=1  -c advice.detachedHead=false --single-branch --branch "$SET_MISC_VERS" https://github.com/openresty/set-misc-nginx-module.git \
            && git clone --depth=1  -c advice.detachedHead=false --single-branch --branch "$NDK_VERS" https://github.com/vision5/ngx_devel_kit.git \
            && git clone --depth=1  -c advice.detachedHead=false --single-branch --branch "$ECHO_VERS" https://github.com/openresty/echo-nginx-module.git \
            && git clone --depth=1  -c advice.detachedHead=false --single-branch --branch "$HEADER_VERS" https://github.com/openresty/headers-more-nginx-module.git \
            && git clone --depth=1  -c advice.detachedHead=false --single-branch --branch "$LUA_VERS" https://github.com/openresty/lua-nginx-module \
            && git clone --depth=1  -c advice.detachedHead=false --single-branch --branch "$RESTY_CORE_VERS" https://github.com/openresty/lua-resty-core.git && cd lua-resty-core && make install LUA_LIB_DIR=/usr/local/share/lua/5.1 && cd .. \
            && git clone --depth=1  -c advice.detachedHead=false --single-branch --branch "$RESTY_LRU_VERS" https://github.com/openresty/lua-resty-lrucache.git && cd lua-resty-lrucache && make install LUA_LIB_DIR=/usr/local/share/lua/5.1
ARG MS_NG_VERS
RUN         apt-get -y --no-install-recommends install nginx \
            && git clone --depth=1  -c advice.detachedHead=false --single-branch --branch $MS_NG_VERS https://github.com/owasp-modsecurity/ModSecurity-nginx.git \
            && apt-get source nginx && CARGS=$(nginx -V 2>&1 | grep "^configure arguments:" | cut -d' ' -f3-) \
            && NGINX_VERSION=$(nginx -V 2>&1 | grep "^nginx version:" | cut -d/ -f2) && cd "nginx-${NGINX_VERSION}" \
            && export LUAJIT_LIB=/usr/lib/x86_64-linux-gnu && export LUAJIT_INC=/usr/include/luajit-2.1 \
            && eval "./configure --add-dynamic-module=../ngx_devel_kit --add-dynamic-module=../set-misc-nginx-module --add-dynamic-module=../ModSecurity-nginx --add-dynamic-module=../echo-nginx-module --add-dynamic-module=../headers-more-nginx-module --add-dynamic-module=../lua-nginx-module ${CARGS}" \
            && make -j"$(nproc)" modules && cp -p objs/*.so /usr/lib/nginx/modules/
WORKDIR /
ARG CRS_VERSION
RUN mkdir -p /usr/local/coreruleset && curl -sL --output /tmp/${CRS_VERSION}.tar.gz https://github.com/coreruleset/coreruleset/archive/refs/tags/${CRS_VERSION}.tar.gz && \
    tar xf /tmp/${CRS_VERSION}.tar.gz --strip-components=1 -C /usr/local/coreruleset && rm /tmp/${CRS_VERSION}.tar.gz
RUN mkdir /runtime-libs \
    && for file in $(which nginx) \
                   $(ls /usr/lib/nginx/modules/*so) \
                   /usr/local/modsecurity/lib/libmodsecurity.so \
                   /usr/lib/x86_64-linux-gnu/lua/5.1/zlib.so; do \
          ldd "$file" | grep -o '/[^ ]*' | grep -v local; \
       done | sort -u > /tmp/libs.txt \
    && test -s /tmp/libs.txt \
    && echo "/usr/lib/x86_64-linux-gnu/lua/5.1/zlib.so" >> /tmp/libs.txt \
    && xargs -a /tmp/libs.txt cp --parents -L -t /runtime-libs/ \
    && find /runtime-libs -type f | sort
RUN ln -sf /dev/stdout /var/log/nginx/access.log && \
    ln -sf /dev/stderr /var/log/nginx/error.log && \
    mkdir -p /var/tmp/run && chmod --reference=/var/run /var/tmp/run
RUN nginx -v 2>&1 | sed -e 's/nginx /nginx_/' >/.version && \
    printf "NDK: %s\nset_misc: %s\nModSecurity-nginx: %s\nModSecurity: %s\necho-nginx-module: %s\nheaders-more-nginx-module: %s\nlua-nginx-module: %s\nlua-resty-core: %s\nCoreruleset: %s\n" "${NDK_VERS}" "${SET_MISC_VERS}" "${MS_NG_VERS}" "${MS_VERS}" "${ECHO_VERS}" "${HEADER_VERS}" "${LUA_VERS}" "${RESTY_CORE_VERS}" "${CRS_VERSION}" >> /.version

FROM scratch AS run
ARG MS_VERS
ARG MS_NG_VERS
ARG NDK_VERS
ARG SET_MISC_VERS
ARG CRS_VERSION
LABEL version.modsecurity="${MS_VERS}"
LABEL version.modsecurity-nginx="${MS_NG_VERS}"
LABEL version.ndk="${NDK_VERS}"
LABEL version.set-misc="${SET_MISC_VERS}"
LABEL version.crs="${CRS_VERSION}"
ARG CRS_VERSION
COPY --from=build /etc/passwd /etc/passwd
COPY --from=build /etc/group /etc/group
COPY --from=build /usr/sbin/nginx /usr/sbin/nginx
COPY --from=build /usr/lib/nginx/modules /usr/lib/nginx/modules
COPY --from=build /runtime-libs/ /
COPY --from=build /etc/nginx /etc/nginx
COPY --from=build /var/cache/nginx /var/cache/nginx
COPY --from=build /var/tmp/run /var/run
COPY --from=build /var/log/nginx /var/log/nginx
COPY --from=build /usr/local/coreruleset /usr/local/coreruleset
COPY --from=build /usr/local/modsecurity/lib /usr/local/modsecurity/lib
COPY --from=build /usr/local/share/lua/5.1 /usr/local/share/lua/5.1
COPY --from=build /tmp/custom-build/ModSecurity/unicode.mapping /etc/nginx/
COPY --from=build /.version /.version
EXPOSE 80 443
CMD ["nginx", "-g", "daemon off;"]

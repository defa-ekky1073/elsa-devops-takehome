# syntax=docker/dockerfile:1
# Toolbox: kubectl, helm, terraform, k6, k3d, docker CLI. Multi-arch (amd64/arm64).
# Every downloaded binary is verified against the publisher's SHA256 before install.
# Runs as root on purpose: it drives the host Docker socket to create k3d containers.
FROM debian:12-slim
ARG TARGETARCH
ARG KUBECTL_VERSION=v1.31.14
ARG HELM_VERSION=v4.3.3
ARG TERRAFORM_VERSION=1.17.3
ARG K6_VERSION=v2.4.0
ARG K3D_VERSION=v5.8.3
RUN apt-get update && apt-get -y --no-install-recommends upgrade \
 && apt-get install -y --no-install-recommends ca-certificates curl unzip jq git bash docker.io python3 \
 && rm -rf /var/lib/apt/lists/*
RUN set -eux; cd /tmp; \
    # kubectl
    curl -fsSLO "https://dl.k8s.io/release/${KUBECTL_VERSION}/bin/linux/${TARGETARCH}/kubectl"; \
    echo "$(curl -fsSL https://dl.k8s.io/release/${KUBECTL_VERSION}/bin/linux/${TARGETARCH}/kubectl.sha256)  kubectl" | sha256sum -c -; \
    install -m0755 kubectl /usr/local/bin/kubectl; \
    # helm
    H="helm-${HELM_VERSION}-linux-${TARGETARCH}.tar.gz"; \
    curl -fsSLO "https://get.helm.sh/${H}"; \
    echo "$(curl -fsSL https://get.helm.sh/${H}.sha256sum | cut -d' ' -f1)  ${H}" | sha256sum -c -; \
    tar -xzf "${H}" --strip-components=1 -C /usr/local/bin "linux-${TARGETARCH}/helm"; \
    # terraform
    T="terraform_${TERRAFORM_VERSION}_linux_${TARGETARCH}.zip"; \
    curl -fsSLO "https://releases.hashicorp.com/terraform/${TERRAFORM_VERSION}/${T}"; \
    curl -fsSL "https://releases.hashicorp.com/terraform/${TERRAFORM_VERSION}/terraform_${TERRAFORM_VERSION}_SHA256SUMS" | grep " ${T}$" | sha256sum -c -; \
    unzip -q "${T}" terraform -d /usr/local/bin; \
    # k6
    K="k6-${K6_VERSION}-linux-${TARGETARCH}.tar.gz"; \
    curl -fsSLO "https://github.com/grafana/k6/releases/download/${K6_VERSION}/${K}"; \
    curl -fsSL "https://github.com/grafana/k6/releases/download/${K6_VERSION}/k6-${K6_VERSION}-checksums.txt" | grep " ${K}$" | sha256sum -c -; \
    tar -xzf "${K}" --strip-components=1 -C /usr/local/bin "k6-${K6_VERSION}-linux-${TARGETARCH}/k6"; \
    # k3d
    curl -fsSLO "https://github.com/k3d-io/k3d/releases/download/${K3D_VERSION}/k3d-linux-${TARGETARCH}"; \
    curl -fsSL "https://github.com/k3d-io/k3d/releases/download/${K3D_VERSION}/checksums.txt" | grep " _dist/k3d-linux-${TARGETARCH}$" | sed 's#  _dist/#  #' | sha256sum -c -; \
    install -m0755 "k3d-linux-${TARGETARCH}" /usr/local/bin/k3d; \
    chmod +x /usr/local/bin/*; rm -f /tmp/*
ENV KUBECONFIG=/kube/config
WORKDIR /workspace
# Root on purpose (drives the host Docker socket for k3d); this is a dev toolbox, not a service.
# nosemgrep: dockerfile.security.missing-user.missing-user
CMD ["sleep", "infinity"]

# syntax=docker/dockerfile:1
# Toolbox: kubectl, helm, terraform, k6, k3d, docker CLI. Multi-arch (amd64/arm64).
FROM debian:12-slim
ARG TARGETARCH
ARG KUBECTL_VERSION=v1.33.5
ARG HELM_VERSION=v3.19.0
ARG TERRAFORM_VERSION=1.13.3
ARG K6_VERSION=v1.3.0
ARG K3D_VERSION=v5.8.3
RUN apt-get update && apt-get install -y --no-install-recommends \
      ca-certificates curl unzip jq git bash docker.io python3 \
    && rm -rf /var/lib/apt/lists/* \
    && curl -fsSL -o /usr/local/bin/kubectl "https://dl.k8s.io/release/${KUBECTL_VERSION}/bin/linux/${TARGETARCH}/kubectl" \
    && curl -fsSL "https://get.helm.sh/helm-${HELM_VERSION}-linux-${TARGETARCH}.tar.gz" | tar -xz --strip-components=1 -C /usr/local/bin "linux-${TARGETARCH}/helm" \
    && curl -fsSL -o /tmp/tf.zip "https://releases.hashicorp.com/terraform/${TERRAFORM_VERSION}/terraform_${TERRAFORM_VERSION}_linux_${TARGETARCH}.zip" \
    && unzip -q /tmp/tf.zip -d /usr/local/bin && rm /tmp/tf.zip \
    && curl -fsSL "https://github.com/grafana/k6/releases/download/${K6_VERSION}/k6-${K6_VERSION}-linux-${TARGETARCH}.tar.gz" | tar -xz --strip-components=1 -C /usr/local/bin "k6-${K6_VERSION}-linux-${TARGETARCH}/k6" \
    && curl -fsSL -o /usr/local/bin/k3d "https://github.com/k3d-io/k3d/releases/download/${K3D_VERSION}/k3d-linux-${TARGETARCH}" \
    && chmod +x /usr/local/bin/*
ENV KUBECONFIG=/kube/config
WORKDIR /workspace
CMD ["sleep", "infinity"]

# Copyright 2026 BitWise Media Group Ltd
# SPDX-License-Identifier: MIT

variable "name" {
  description = <<-EOT
    The application's short name: the seed release is application-<name>, the seed objects <name>-manifests, the
    Kustomization <name> and the vars ConfigMap <name>-vars, all in the cluster's flux namespace. Must not be seeded
    by the cluster root as well (an applications key there) - an application lives in exactly one root.
  EOT
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^[a-z]([a-z0-9-]{0,30}[a-z0-9])?$", var.name))
    error_message = "name must be a short lowercase RFC-1035 label of at most 32 characters (it names the seed objects <name>-manifests and Kustomization <name>)."
  }

  validation {
    condition = !contains([
      "flux-system", "flux", "cilium", "kyverno", "kyverno-policies", "cert-manager", "cert-manager-issuers",
      "external-dns", "gateway", "gateway-api-crds", "aws-load-balancer-controller", "rbac", "secret-sync", "dex",
      "flux-web", "arc", "platform", "cluster-inputs",
      "karpenter", "kube-prometheus-stack", "auth-proxy",
    ], var.name)
    error_message = "name must not reuse a platform Kustomization or component name (flux-system, flux, cilium, kyverno, kyverno-policies, cert-manager, cert-manager-issuers, external-dns, gateway, gateway-api-crds, aws-load-balancer-controller, rbac, secret-sync, dex, flux-web, arc, platform, cluster-inputs, karpenter, kube-prometheus-stack, auth-proxy) - the registry and the flux namespace are one flat namespace."
  }
}

variable "cluster" {
  description = <<-EOT
    The cluster to publish to: pass the cluster root's application_target output verbatim (through
    terraform_remote_state or any other channel) rather than composing it by hand.
      - name: the EKS cluster name; prefixes every IAM role (<name>-<key>, <name>-secrets-<ns>-<sa>).
      - namespace: the flux namespace the seed and vars live in.
      - platform_registry: the platform registry url (<account>.dkr.ecr.<region>.amazonaws.com/<prefix>); images
        beneath it are listed and pulled with the flux controllers' Pod Identity.
      - tree: the per-cloud tree the cluster syncs (flux.sync.path), the default image path ./deploy/<tree>.
      - issuer: the keyless signing issuer, the default for image.verify.issuer; null on a KMS-keyed cluster.
      - keyed: whether the cluster verifies with a KMS signing key (the cosign-pub Secret exists only then).
      - oidc_provider_arn / oidc_issuer: the cluster's IRSA OIDC provider and its issuer host (no scheme), which
        the podless secret-sync reader roles trust.
      - secret_prefix: the SECRET_PREFIX the readers' Secrets Manager grant is scoped to.
      - node_role_arn / node_subnet_ids / cluster_security_group_id / version / endpoint / certificate_authority /
        service_cidr: node facts this module does not read. The module owns no capacity; application_target carries
        them for a modules/node-group call beside this one, and they are optional here only so the output passes
        straight through.
  EOT
  type = object({
    name              = string
    namespace         = string
    platform_registry = string
    tree              = string
    issuer            = optional(string)
    keyed             = bool
    oidc_provider_arn = string
    oidc_issuer       = string
    secret_prefix     = string

    node_role_arn             = optional(string)
    node_subnet_ids           = optional(set(string), [])
    cluster_security_group_id = optional(string)

    version               = optional(string)
    endpoint              = optional(string)
    certificate_authority = optional(string)
    service_cidr          = optional(string)
  })
  nullable = false

  validation {
    condition     = var.cluster.keyed || var.cluster.issuer != null
    error_message = "cluster.issuer is required on a keyless cluster (cluster.keyed = false) - it is the default issuer every keyless image verifies against."
  }
}

variable "image" {
  description = <<-EOT
    The application's manifest image. Becomes one seed, application-<name>: a ResourceSetInputProvider and
    ResourceSet named <name>-manifests that resolve the newest tag matching semver (or the channel), verify the
    image's cosign signature and apply path from it as Kustomization <name>. Unlike a cluster root applications
    entry, terraform owns both objects on every apply, so the range or channel moves in the same apply as the
    infrastructure the application's next release needs. The image must not ship its own copies of them (flux/), or
    its Kustomization re-applies them on every reconcile and fights this module. Destroying the module uninstalls
    the seed and prunes the application.
      - url: the image without a tag or digest. An ECR url must live under cluster.platform_registry (the flux
        controllers pull it with their Pod Identity and list its tags through the ECR API); any other registry is
        listed and pulled generically, optionally with pull_secret (a kubernetes.io/dockerconfigjson Secret in the
        flux namespace that both the tag listing and the pull read).
      - semver: the tag range the seed follows (default >=0.0.0, every release); a range matching no tag prunes the
        application. With channel edge it bounds the channel instead, and needs a pre-release bound because edge
        builds are pre-releases: ^1.0.0-0 follows every edge build up to the next breaking change (on 0.x,
        ^0.2.0-0 stops before the next minor).
      - channel: edge or stable, so a cluster can follow a channel before any release exists. No tag moves: a
        channel is its newest immutable build, edge <next version>-edge.<UTC yyyymmddhhmmss>.g<short commit>
        (0.1.0-edge.20261109153012.g70d3589) from every push to main that cuts no release, stable the plain vX.Y.Z
        that cutting a release adds to the newest edge build of that version. edge follows semver (default
        >=0.0.0-0) narrowed by an includeTag regexp for its builds; stable follows >=0.0.0, which excludes
        pre-releases, and takes no semver.
      - path: the Kustomization path inside the image (default ./deploy/<cluster.tree>).
      - depends_on: platform Kustomizations the application waits for (default kyverno-policies).
      - verify: keyless (subject, a Fulcio certificate-subject regexp; issuer defaults to cluster.issuer) XOR keyed
        (the cosign-pub public-key Secret, KMS-keyed clusters only).
  EOT
  type = object({
    url        = string
    semver     = optional(string)
    channel    = optional(string)
    path       = optional(string)
    interval   = optional(string, "30m")
    depends_on = optional(set(string), ["kyverno-policies"])
    verify = object({
      issuer  = optional(string)
      subject = optional(string)
      keyed   = optional(bool, false)
    })
    pull_secret = optional(string)
    prune       = optional(bool, true)
    wait        = optional(bool, true)
    timeout     = optional(string, "5m")
  })
  nullable = false

  validation {
    condition     = can(regex("^oci://[a-z0-9.-]+(:[0-9]+)?(/[a-z0-9._-]+)+$", var.image.url))
    error_message = "image.url must be oci://<host>/<repository> with no tag or digest (the seed resolves the tag from semver)."
  }

  validation {
    condition     = var.image.channel == null || contains(["edge", "stable"], coalesce(var.image.channel, "-"))
    error_message = "image.channel must be edge or stable."
  }

  validation {
    condition     = var.image.semver == null || var.image.channel != "stable"
    error_message = "image.semver combines with channel edge only: stable with a range is the range alone (set semver without a channel)."
  }

  validation {
    condition     = var.image.semver == null || var.image.channel != "edge" || can(regex("[0-9]-[0-9A-Za-z]", coalesce(var.image.semver, "-")))
    error_message = "image.semver with channel edge needs a pre-release bound (^1.0.0-0, <2.0.0-0 >=1.0.0-0): edge builds are pre-releases, so a range without one admits none, which empties the seed and prunes the application."
  }

  validation {
    condition     = !can(regex("^oci://[0-9]{12}\\.dkr\\.ecr\\.", var.image.url)) || startswith(var.image.url, "oci://${var.cluster.platform_registry}/")
    error_message = "An ECR-hosted image.url must live under cluster.platform_registry - the flux controllers hold pull rights on that prefix alone, and its tags are listed through the ECR API with the same identity."
  }

  validation {
    condition     = (var.image.verify.subject != null) != var.image.verify.keyed
    error_message = "image.verify must be keyless (subject) or keyed, never both or neither - an unverified application image is never applied."
  }

  validation {
    condition     = !var.image.verify.keyed || var.cluster.keyed
    error_message = "image.verify.keyed requires a KMS-keyed cluster (cluster.keyed): the cosign-pub Secret only exists in KMS mode."
  }

  validation {
    condition     = var.image.verify.subject == null || var.image.verify.issuer != null || !var.cluster.keyed
    error_message = "A keyless image on a KMS-keyed cluster must set image.verify.issuer explicitly - there is no keyless issuer to default onto."
  }

  validation {
    condition     = var.image.pull_secret == null || !startswith(var.image.url, "oci://${var.cluster.platform_registry}/")
    error_message = "image.pull_secret only applies to images outside the platform registry - the platform registry is pulled with the flux controllers' Pod Identity."
  }
}

variable "vars" {
  description = <<-EOT
    The application's own substitution values, rendered as the <name>-vars ConfigMap in the flux namespace, which
    its Kustomization substitutes from beside cluster-vars. Terraform-reconciled (the inputs release), so changes
    flow through this root's applies. Keys must be SCREAMING_SNAKE_CASE, matching the substitution syntax.
  EOT
  type        = map(string)
  nullable    = false
  default     = {}

  validation {
    condition     = alltrue([for key in keys(var.vars) : can(regex("^[A-Z][A-Z0-9_]*$", key))])
    error_message = "vars must use SCREAMING_SNAKE_CASE keys (^[A-Z][A-Z0-9_]*$), the shape flux substitution reads."
  }
}

variable "namespaces" {
  description = <<-EOT
    Namespaces created ahead of the application (e.g. so out-of-band secrets can land before Flux deploys into
    them), labelled app.kubernetes.io/managed-by: application-<name>; the image's kustomizations adopt them via
    server-side apply. A namespace the cluster root already pre-creates (flux.namespaces) cannot be listed here too.
  EOT
  type        = set(string)
  nullable    = false
  default     = []

  validation {
    condition     = alltrue([for namespace in var.namespaces : can(regex("^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$", namespace))])
    error_message = "namespaces entries must be RFC-1123 labels."
  }
}

variable "workload_grants" {
  description = <<-EOT
    Workload IAM grants, keyed by a short name: each entry becomes one IAM role (<cluster.name>-<key>) carrying the
    given policy document, bound to its namespace/service-account pair through an EKS Pod Identity association -
    the same shape and role names as the cluster root's workload_grants. Podless secret-sync readers can't bind
    through Pod Identity; list those under secret_readers instead.
  EOT
  type = map(object({
    namespace       = string
    service_account = string
    policy          = string
  }))
  nullable = false
  default  = {}

  validation {
    condition     = alltrue([for key in keys(var.workload_grants) : can(regex("^[a-z]([a-z0-9-]{0,38})$", key))])
    error_message = "workload_grants keys must be short lowercase RFC-1035 labels (they suffix the IAM role name <cluster>-<key>)."
  }

  validation {
    condition = alltrue([
      for key in keys(var.workload_grants) :
      !contains(["external-dns", "cert-manager", "otel-collector", "aws-load-balancer-controller"], key)
      && !startswith(key, "kyverno-") && !startswith(key, "secrets-")
    ])
    error_message = "workload_grants keys must not collide with the platform grants (external-dns, cert-manager, otel-collector, aws-load-balancer-controller, kyverno-*) or the secrets-* reader roles."
  }

  validation {
    condition     = alltrue([for grant in values(var.workload_grants) : can(jsondecode(grant.policy))])
    error_message = "Each workload_grants entry's policy must be an IAM policy document (JSON)."
  }
}

variable "secret_readers" {
  description = <<-EOT
    The KSAs the secrets-store-sync-controller runs as when materialising this application's SecretSync objects.
    Each pair gets a podless IRSA reader role <cluster.name>-secrets-<namespace>-<service_account>, trusted by the
    cluster's OIDC provider and allowed to read every Secrets Manager secret under cluster.secret_prefix - the role
    the manifests reach as $${SECRETS_ROLE_PREFIX}<namespace>-<service_account>. A pair the cluster root already
    lists (workload_identity.secret_readers, or one the SSO surface derives) cannot be listed here too.
  EOT
  type = set(object({
    namespace       = string
    service_account = string
  }))
  nullable = false
  default  = []
}

variable "tags" {
  description = "Tags applied to the IAM roles and Pod Identity associations this module creates."
  type        = map(string)
  nullable    = false
  default     = {}
}

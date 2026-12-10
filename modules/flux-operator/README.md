# flux-operator

The flux bootstrap chain: three helm releases plus one per application take an empty cluster to a reconciling GitOps
platform in one apply - `flux-operator` (the operator and its CRDs), `cluster-inputs` (the local chart carrying the
`cluster-vars` ConfigMap, the per-application `<key>-vars` ConfigMaps and pre-created namespaces), `flux-instance` (the
`FluxInstance` the operator materialises controllers from, syncing the platform entrypoint image), and
`application-<key>` (the local `application` chart: the `ResourceSetInputProvider` + `ResourceSet` named
`<key>-manifests` that resolve, verify and apply one application image).

The operator, instance and application releases are **bootstrap-only** (`ignore_changes`): the platform's flux
component adopts the first two by release name and follows the newest mirrored charts, so a flux-containers publish -
never a terraform apply - upgrades flux on a running cluster; each application image ships its own copy of its seed
objects and owns them from its first reconcile. `cluster-inputs` stays terraform-reconciled, so cluster-vars and
`<key>-vars` changes flow through applies.

Signature enforcement on the platform entrypoint rides in as a kustomize patch on the generated `flux-system`
OCIRepository, since `FluxInstance.spec.sync` has no verify field; for the same reason a second patch adds
`postBuild.substituteFrom: cluster-vars` to the generated `flux-system` Kustomization, so the entrypoint reads the
cluster vars. Each application seed verifies its own image in the
`OCIRepository` the `ResourceSet` emits: keyless (issuer + subject) or keyed against the `cosign-pub` Secret. The
registry, never the cloud, picks how an image is listed and pulled - `ECRArtifactTag` / `provider: aws` under the
platform prefix (the controllers' Pod Identity), `OCIArtifactTag` / `provider: generic` with an optional pull secret
anywhere else.

<!-- --8<-- [start:tf-docs] -->
<!-- BEGIN_TF_DOCS -->
## Requirements

| Name | Version |
| ---- | ------- |
| terraform | >= 1.11, < 2 |
| aws | >= 6.0, < 7 |
| helm | >= 3, < 4 |

## Providers

| Name | Version |
| ---- | ------- |
| aws | >= 6.0, < 7 |
| helm | >= 3, < 4 |

## Modules

No modules.

## Resources

| Name | Type |
| ---- | ---- |
| [aws_eks_pod_identity_association.flux](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/eks_pod_identity_association) | resource |
| [aws_iam_role.flux](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role) | resource |
| [aws_iam_role_policy.flux](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy) | resource |
| [helm_release.application](https://registry.terraform.io/providers/hashicorp/helm/latest/docs/resources/release) | resource |
| [helm_release.cluster_inputs](https://registry.terraform.io/providers/hashicorp/helm/latest/docs/resources/release) | resource |
| [helm_release.flux_instance](https://registry.terraform.io/providers/hashicorp/helm/latest/docs/resources/release) | resource |
| [helm_release.flux_operator](https://registry.terraform.io/providers/hashicorp/helm/latest/docs/resources/release) | resource |
| [aws_iam_policy_document.assume_role](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document) | data source |
| [aws_iam_policy_document.registry_read](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document) | data source |

## Inputs

| Name | Description | Type | Default | Required |
| ---- | ----------- | ---- | ------- | :------: |
| cluster\_name | Name of the EKS cluster the Pod Identity associations are created on. | `string` | n/a | yes |
| distribution | Flux distribution: version constraint and the registry hosting the mirrored fluxcd controller images. artifact<br/>optionally names an OCI artifact carrying the operator's manifests; null (the default) uses the manifests embedded<br/>in the operator image. The operator pulls an artifact anonymously (it has no pull secret here and never uses its<br/>Pod Identity for this), so one in a private registry such as ECR cannot be read. | <pre>object({<br/>    version  = string<br/>    registry = string<br/>    artifact = optional(string)<br/>  })</pre> | n/a | yes |
| instance\_chart | flux-instance helm chart location (renders the FluxInstance CR; avoids the kubernetes\_manifest plan-time CRD<br/>problem). A null version installs the latest available at create and pins it in state. | <pre>object({<br/>    repository = string<br/>    version    = optional(string)<br/>  })</pre> | n/a | yes |
| operator\_chart | flux-operator helm chart location: the platform registry's charts/flux-operator, published by flux-containers<br/>(the artifact store must be populated before the first cluster bootstraps). A null version installs the latest<br/>available at create and pins it in state - later applies don't auto-upgrade. | <pre>object({<br/>    repository = string # e.g. oci://<registry>/charts<br/>    version    = optional(string)<br/>  })</pre> | n/a | yes |
| registry\_arn | ARN pattern covering every repository beneath the platform registry prefix; the controllers' read grants are scoped to it. | `string` | n/a | yes |
| signed\_identity | Cosign verification enforced on the generated flux-system OCIRepository, so an unsigned or tampered manifests<br/>artifact is never applied. Exactly one mode: keyless (issuer + manifests\_subject, Go regexps over the Fulcio<br/>certificate) or a signing key's public half (kms\_public\_key\_pem, distributed as the cosign-pub Secret the verify<br/>patch references - source-controller verifies against the public key and never calls the signing service). | <pre>object({<br/>    issuer             = optional(string)<br/>    manifests_subject  = optional(string)<br/>    kms_public_key_pem = optional(string)<br/>  })</pre> | n/a | yes |
| sync | Cluster sync source: the platform entrypoint artifact in the platform registry and the path within it. ref is<br/>the FluxInstance's sync ref (a channel name or a version). semver, when set, is patched onto the generated<br/>OCIRepository's spec.ref in place of that tag (with semver\_filter as its semverFilter when non-empty), so the<br/>sync follows the newest immutable build of a channel rather than one moving tag; null keeps ref as the tag. | <pre>object({<br/>    url           = string # oci://<registry>/manifests/platform<br/>    ref           = string # channel (stable, edge) or exact version<br/>    semver        = optional(string)<br/>    semver_filter = optional(string, "")<br/>    path          = string # the per-cloud tree ("aws" for this module)<br/>    interval      = optional(string, "5m")<br/>  })</pre> | n/a | yes |
| application\_vars | Per-application substitution ConfigMaps rendered by the cluster-inputs chart: one <key>-vars ConfigMap per<br/>entry, which the application's Kustomization substitutes from beside cluster-vars. Terraform-reconciled, so<br/>changes flow through applies. | `map(map(string))` | `{}` | no |
| applications | Application manifest images to seed, keyed by short name, with every default already resolved by the caller.<br/>Each entry becomes one bootstrap-only helm release of the local application chart: a ResourceSetInputProvider<br/>and ResourceSet named <key>-manifests in the namespace, which resolve the newest tag matching semver, verify<br/>the image (keyless issuer + subject, or keyed against the cosign-pub Secret) and apply path from it as<br/>Kustomization <key>. platform says whether the image lives in the platform registry: then the flux controllers<br/>list its tags through the ECR API (ECRArtifactTag) and pull it with their Pod Identity (provider aws);<br/>otherwise the generic OCI listing and pull apply (OCIArtifactTag / generic), with pull\_secret naming a<br/>kubernetes.io/dockerconfigjson Secret in the namespace when the registry needs credentials. The image ships<br/>the same two seed objects and owns them from its first reconcile; the release is never reconciled again<br/>(ignore\_changes), and uninstalling it (removing the key) is what removes the application. | <pre>map(object({<br/>    url        = string<br/>    platform   = bool<br/>    semver     = string<br/>    path       = string<br/>    interval   = string<br/>    depends_on = set(string)<br/>    verify = object({<br/>      keyed   = bool<br/>      issuer  = optional(string)<br/>      subject = optional(string)<br/>    })<br/>    pull_secret = optional(string)<br/>    prune       = bool<br/>    wait        = bool<br/>    timeout     = string<br/>  }))</pre> | `{}` | no |
| cluster\_vars | The cluster-vars ConfigMap contents - every value the platform manifests (and any application) substitute via<br/>postBuild.substituteFrom. | `map(string)` | `{}` | no |
| image\_mirror | Registry prefix that mirrors upstream images under their original host and path, e.g. <registry>/images: the<br/>flux-operator image is then pulled from <prefix>/ghcr.io/controlplaneio-fluxcd/flux-operator rather than ghcr.io.<br/>Null keeps the chart's upstream default. | `string` | `null` | no |
| kustomize\_patches | Extra kustomize patches applied to the generated Flux instance objects, on top of the built-in controller<br/>nodeSelector, flux-system OCIRepository verify and flux-system Kustomization cluster-vars substitution patches. | `list(any)` | `[]` | no |
| namespace | Namespace for the flux-operator and Flux controllers. | `string` | `"flux-system"` | no |
| namespaces | Namespaces pre-created by the cluster-inputs chart (e.g. workload namespaces that must exist before their secrets<br/>arrive out-of-band); flux kustomizations adopt them via server-side apply. | `list(string)` | `[]` | no |
| tags | Tags applied to the IAM roles and Pod Identity associations this module creates. | `map(string)` | `{}` | no |
| web\_config\_secret\_name | Name of a Secret in the namespace whose config.yaml key carries the Web Config API document for the Flux Status web<br/>UI (SSO, base URL). The operator hot-reloads it, so the Secret may arrive after bootstrap. Null runs the web server<br/>unconfigured (anonymous, defaults). | `string` | `null` | no |

## Outputs

| Name | Description |
| ---- | ----------- |
| applications | The application seeds, keyed as var.applications: the bootstrap-only helm release name, the namespace the seed<br/>objects (<key>-manifests) live in, and the tag-listing provider the registry selected (ECRArtifactTag under the<br/>platform prefix, OCIArtifactTag elsewhere). |
| images | Where the bootstrap releases pull from beyond their charts, read back from the rendered release values: the<br/>flux-operator image repository (null when the chart's upstream default applies), the registry the Flux controller<br/>images come from, and the distribution artifact (null when the operator builds from its embedded manifests). |
| namespace | The flux namespace, once the flux-operator release has created it. |
| registry\_reader\_roles | IAM role ARNs the flux controllers assume through Pod Identity - the identities that read the platform registry. |
<!-- END_TF_DOCS -->
<!-- --8<-- [end:tf-docs] -->
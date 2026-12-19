# SSO/ID連携デモ: 外部SAML IdPを信頼するロールの「信頼条件(SAML:aud)欠落＝過大信頼」＋「権限過大」を
# 意図的に再現する。§4.9 CSPM(SAR-CSPM-001/015)が外部IdP連携の誤設定を所見化できるかの検証用。
# enable_sso_demo=false のとき一切作らない。apply はユーザー。
#
# 注意: ダミーIdPの署名鍵(秘密鍵)は Terraform state に保存される。検証後は
#       -var enable_sso_demo=false で破棄すること（stateが漏れると理論上Assume経路になりうるため）。

variable "enable_sso_demo" {
  description = "SSO/ID連携のCSPM検証用に、意図的に過大信頼なSAMLフェデレーションを作る"
  type        = bool
  default     = false
}

# ダミー社内IdPの署名証明書（公開証明書のみメタデータに埋め込む。秘密鍵はメタデータ生成に使うのみ）
resource "tls_private_key" "sso_idp" {
  count     = var.enable_sso_demo ? 1 : 0
  algorithm = "RSA"
  rsa_bits  = 2048
}

resource "tls_self_signed_cert" "sso_idp" {
  count           = var.enable_sso_demo ? 1 : 0
  private_key_pem = tls_private_key.sso_idp[0].private_key_pem
  subject {
    common_name  = "dast-demo-corp-idp"
    organization = "dast-demo"
  }
  validity_period_hours = 8760
  allowed_uses          = ["digital_signature", "cert_signing"]
}

locals {
  sso_idp_entity_id = "https://corp-idp.dast-demo.example.com/saml/metadata"
  # PEMのヘッダ/フッタ・改行を除去した base64(DER) 本文
  sso_idp_cert_b64 = replace(replace(replace(
    try(tls_self_signed_cert.sso_idp[0].cert_pem, ""),
  "-----BEGIN CERTIFICATE-----", ""), "-----END CERTIFICATE-----", ""), "\n", "")

  sso_saml_metadata = <<-XML
<?xml version="1.0" encoding="UTF-8"?>
<EntityDescriptor xmlns="urn:oasis:names:tc:SAML:2.0:metadata" entityID="${local.sso_idp_entity_id}">
  <IDPSSODescriptor protocolSupportEnumeration="urn:oasis:names:tc:SAML:2.0:protocol">
    <KeyDescriptor use="signing">
      <KeyInfo xmlns="http://www.w3.org/2000/09/xmldsig#">
        <X509Data>
          <X509Certificate>${local.sso_idp_cert_b64}</X509Certificate>
        </X509Data>
      </KeyInfo>
    </KeyDescriptor>
    <SingleSignOnService Binding="urn:oasis:names:tc:SAML:2.0:bindings:HTTP-Redirect" Location="https://corp-idp.dast-demo.example.com/saml/sso"/>
  </IDPSSODescriptor>
</EntityDescriptor>
XML
}

resource "aws_iam_saml_provider" "corp_idp" {
  count                  = var.enable_sso_demo ? 1 : 0
  name                   = "dast-demo-corp-idp"
  saml_metadata_document = local.sso_saml_metadata
}

# 誤設定: SAML:aud 条件が無い＝そのIdPが発行した任意のassertionでAssume可能（過大信頼）
data "aws_iam_policy_document" "sso_role_trust" {
  count = var.enable_sso_demo ? 1 : 0
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRoleWithSAML"]
    principals {
      type        = "Federated"
      identifiers = [aws_iam_saml_provider.corp_idp[0].arn]
    }
    # 本来は StringEquals "SAML:aud" = "https://signin.aws.amazon.com/saml" を付ける。
    # デモでは意図的に欠落させ過大信頼を再現する。
  }
}

resource "aws_iam_role" "sso_admin" {
  count              = var.enable_sso_demo ? 1 : 0
  name               = "dast-demo-sso-admin"
  assume_role_policy = data.aws_iam_policy_document.sso_role_trust[0].json
  description        = "SSO (SAML) federation demo role. Destroy after the CSPM test."
}

# 権限過大: フェデレーションロールに広範な権限
resource "aws_iam_role_policy_attachment" "sso_admin_power" {
  count      = var.enable_sso_demo ? 1 : 0
  role       = aws_iam_role.sso_admin[0].name
  policy_arn = "arn:aws:iam::aws:policy/PowerUserAccess"
}

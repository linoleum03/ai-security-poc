# WAF+ALB デモ: 対象EC2の前段にALB+WAFv2を置き、既知のIDOR経路 /debug/user* を確定的に403で遮断する。
# enable_waf_demo=false で全リソース無効化（撤去容易）。既存ファイルは変更しない。
variable "enable_waf_demo" {
  description = "WAF+ALBデモを有効化。true で ALB/WAF を作成し /debug/user* を403遮断。"
  type        = bool
  default     = false
}

# ALB用SG: 既存web-SGと同様、許可IPと監査エンジンegressのみ80を許可（インターネット全開にしない）。
resource "aws_security_group" "alb" {
  count       = var.enable_waf_demo ? 1 : 0
  name        = "dast-demo-alb-sg"
  description = "ALB for WAF demo. Inbound 80 restricted to allowed IP and engine egress only."
  vpc_id      = aws_vpc.main.id

  ingress {
    description = "HTTP from allowed IP only"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = [var.allowed_ip]
  }

  dynamic "ingress" {
    for_each = var.engine_egress_ip == "" ? [] : [1]
    content {
      description = "HTTP from DAST audit engine egress IP"
      from_port   = 80
      to_port     = 80
      protocol    = "tcp"
      cidr_blocks = [var.engine_egress_ip]
    }
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = { Name = "dast-demo-alb-sg" }
}

resource "aws_lb" "demo" {
  count              = var.enable_waf_demo ? 1 : 0
  name               = "dast-demo-alb"
  internal           = false
  load_balancer_type = "application"
  security_groups    = [aws_security_group.alb[0].id]
  subnets            = [aws_subnet.public.id, aws_subnet.public_secondary.id]
  tags               = { Name = "dast-demo-alb" }
}

resource "aws_lb_target_group" "demo" {
  count       = var.enable_waf_demo ? 1 : 0
  name        = "dast-demo-tg"
  port        = 80
  protocol    = "HTTP"
  target_type = "instance"
  vpc_id      = aws_vpc.main.id

  health_check {
    path     = "/"
    protocol = "HTTP"
    matcher  = "200-399"
  }

  tags = { Name = "dast-demo-tg" }
}

resource "aws_lb_target_group_attachment" "demo" {
  count            = var.enable_waf_demo ? 1 : 0
  target_group_arn = aws_lb_target_group.demo[0].arn
  target_id        = aws_instance.web.id
  port             = 80
}

resource "aws_lb_listener" "demo" {
  count             = var.enable_waf_demo ? 1 : 0
  load_balancer_arn = aws_lb.demo[0].arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.demo[0].arn
  }
}

# WAFv2 Web ACL（REGIONAL/ALB用）。既定allow、IDOR経路 /debug/user* のみ確定ブロック。
resource "aws_wafv2_web_acl" "demo" {
  count       = var.enable_waf_demo ? 1 : 0
  name        = "dast-demo-web-acl"
  description = "Blocks the known IDOR path /debug/user at the web layer. Web and API defense control."
  scope       = "REGIONAL"

  default_action {
    allow {}
  }

  custom_response_body {
    key          = "blocked_idor"
    content      = "Request blocked by AWS WAF (rule: block-debug-user-idor)."
    content_type = "TEXT_PLAIN"
  }

  rule {
    name     = "block-debug-user-idor"
    priority = 1

    action {
      block {
        custom_response {
          response_code            = 403
          custom_response_body_key = "blocked_idor"
        }
      }
    }

    statement {
      byte_match_statement {
        search_string         = "/debug/user"
        positional_constraint = "STARTS_WITH"
        field_to_match {
          uri_path {}
        }
        # URL_DECODE を先に適用し、/%64ebug/user のようなエンコード迂回も /debug/user として一致させる。
        text_transformation {
          priority = 0
          type     = "URL_DECODE"
        }
        text_transformation {
          priority = 1
          type     = "LOWERCASE"
        }
      }
    }

    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "block-debug-user-idor"
      sampled_requests_enabled   = true
    }
  }

  visibility_config {
    cloudwatch_metrics_enabled = true
    metric_name                = "dast-demo-web-acl"
    sampled_requests_enabled   = true
  }

  tags = { Name = "dast-demo-web-acl" }
}

resource "aws_wafv2_web_acl_association" "demo" {
  count        = var.enable_waf_demo ? 1 : 0
  resource_arn = aws_lb.demo[0].arn
  web_acl_arn  = aws_wafv2_web_acl.demo[0].arn
}

output "alb_dns_name" {
  description = "WAFデモのALB DNS名（DAST invoke の base_url に使う）"
  value       = var.enable_waf_demo ? aws_lb.demo[0].dns_name : null
}

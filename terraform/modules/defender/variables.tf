variable "email" {
  description = "Correo que recibe las alertas de Defender for Cloud"
  type        = string
}

variable "phone" {
  description = "Teléfono de contacto de seguridad (obligatorio para el recurso)"
  type        = string
  default     = "+591-70000000"
}

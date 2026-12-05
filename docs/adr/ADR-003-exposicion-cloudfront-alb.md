# ADR-003: Exposición de los servicios con CloudFront + Ingress (ALB)

**Estado:** Aceptada

## Contexto
El frontend es estático (S3) y debe consumir los microservicios. Se busca un único dominio, HTTPS para el usuario
y enrutamiento por ruta hacia cada servicio, sin exponer los pods directamente.

## Opciones evaluadas
1. **Un `Service` tipo LoadBalancer por microservicio.** Un balanceador por servicio: caro y varias URLs.
2. **Ingress con AWS Load Balancer Controller (ALB) y frontend servido por el mismo clúster.** Un ALB, pero el clúster sirve estáticos.
3. **CloudFront con dos orígenes:** S3 (frontend, vía OAC) y ALB para `/api/*`; el Ingress enruta por ruta a cada servicio.
4. **API Gateway + VPC Link.** Potente, pero más piezas y costo para este alcance.

## Decisión
Opción 3. CloudFront entrega HTTPS con su certificado por defecto, sirve `index.html` desde un bucket S3 **privado** (OAC)
y envía `/api/*` al ALB sin caché. El Ingress (`target-type: ip`) enruta `/api/canchas`, `/api/clientes`,
`/api/reservas` y `/api/disponibilidad`. Como el ALB nace del Ingress, el despliegue ocurre en **dos fases de Terraform**:
la fase 2 añade el origen del ALB a CloudFront cuando ya existe (la automatiza `scripts/up.sh`).

## Consecuencias
- Un solo dominio `*.cloudfront.net`: sin CORS y con HTTPS hacia el usuario.
- El tramo CloudFront → ALB va por HTTP; el ALB es alcanzable públicamente. Mejora futura: restringir el security group del ALB
  a la prefix list de CloudFront y agregar WAF.
- La creación en dos fases agrega un paso, ya automatizado.

## Costo
ALB ≈ 17 USD/mes encendido; CloudFront y S3 casi cero con poco tráfico. Es más barato que un balanceador por servicio.

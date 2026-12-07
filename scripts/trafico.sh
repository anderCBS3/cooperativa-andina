#!/usr/bin/env bash
# Simula el uso de la banca digital: consultas de saldo y transferencias.
# Uso: ./scripts/trafico.sh <IP-o-dominio> [peticiones por segundo, por defecto 2]
# Si no hay cuentas, crea 20 de prueba. Al detenerlo con Ctrl+C muestra la disponibilidad.
DESTINO="$1"; RPS="${2:-2}"
if [ -z "$DESTINO" ]; then echo "Uso: $0 <IP-o-dominio> [peticiones por segundo]"; exit 1; fi
cuentas() { curl -s -m 5 "http://$DESTINO/cuentas" | grep -o '"[0-9]\{10\}"' | tr -d '"'; }
CUENTAS=($(cuentas))
if [ "${#CUENTAS[@]}" -lt 2 ]; then curl -s -m 10 -X POST "http://$DESTINO/cuentas/demo?n=20" >/dev/null; CUENTAS=($(cuentas)); fi
if [ "${#CUENTAS[@]}" -lt 2 ]; then echo "No se pudieron obtener cuentas: ¿la API responde?"; exit 1; fi
ok=0; fallas=0
resumen() {
  total=$((ok + fallas)); echo
  echo "Total: $total  ·  exitosas: $ok  ·  fallidas: $fallas"
  [ "$total" -gt 0 ] && echo "Disponibilidad observada: $(awk "BEGIN { printf \"%.2f\", 100*$ok/$total }") %"
  exit 0
}
trap resumen INT
pausa=$(awk "BEGIN { printf \"%.3f\", 1/$RPS }")
while true; do
  if [ $((RANDOM % 4)) -eq 0 ]; then
    codigo=$(curl -s -o /dev/null -m 3 -w "%{http_code}" -X POST "http://$DESTINO/transferencias/demo?n=1")
    ruta="POST /transferencias"; esperado=201
  else
    c=${CUENTAS[$((RANDOM % ${#CUENTAS[@]}))]}
    codigo=$(curl -s -o /dev/null -m 3 -w "%{http_code}" "http://$DESTINO/cuentas/$c")
    ruta="GET  /cuentas      "; esperado=200
  fi
  if [ "$codigo" = "$esperado" ]; then ok=$((ok + 1)); else fallas=$((fallas + 1)); fi
  printf '%s  %s  %s\n' "$(date +%H:%M:%S)" "$ruta" "$codigo"
  sleep "$pausa"
done

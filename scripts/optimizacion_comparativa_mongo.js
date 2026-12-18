use ("BDventas")

// 1. ANTES: Consulta sin optimizar (función $dateToString sobre fecha_venta y sin proyección)
db.Ventas.find({
  $expr: {
    $eq: [
      { $dateToString: { format: "%Y-%m", date: "$fecha_venta" } },
      "2026-01"
    ]
  },
  estado: "Pagada"
}).explain("executionStats")

// 2. DESPUÉS: Filtro por rango de fechas ($gte / $lt) y proyección limitada
db.Ventas.find(
  {
    fecha_venta: {
      $gte: ISODate("2026-01-01T00:00:00Z"),
      $lt: ISODate("2026-02-01T00:00:00Z")
    },
    estado: "Pagada"
  },
  { _id: 1, idcliente: 1, fecha_venta: 1, importe: 1 }
).explain("executionStats")

// 3. Revisar estadísticas de la colección (equivalente indicado en la guía para MongoDB)
db.Ventas.stats()
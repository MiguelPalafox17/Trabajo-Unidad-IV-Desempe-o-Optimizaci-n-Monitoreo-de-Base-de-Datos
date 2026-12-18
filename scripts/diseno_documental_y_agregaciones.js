use ("BDventas")

// Verificar índices actuales
db.Ventas.getIndexes()

// Consulta filtrada y ordenada
db.Ventas.find({ estado: "Pagada" })
  .sort({ fecha_venta: -1 })
  .explain("executionStats")

// Variante con .limit(10) para simular últimas 10 ventas pagadas
db.Ventas.find({ estado: "Pagada" })
  .sort({ fecha_venta: -1 })
  .limit(10)
  .explain("executionStats")

// Estadísticas de uso de índices
db.Ventas.aggregate([{ $indexStats: {} }])


// Resultados del pipeline - total de ventas pagadas y número de operaciones por cliente
db.Ventas.aggregate([
  { $match: { estado: "Pagada" } },
  {
    $group: {
      _id: "$idcliente",
      totalVentas: { $sum: "$importe" },
      operaciones: { $sum: 1 }
    }
  },
  { $sort: { totalVentas: -1 } },
  { $limit: 10 }
])

// Plan y estadísticas de ejecución del pipeline
db.Ventas.explain("executionStats").aggregate([
  { $match: { estado: "Pagada" } },
  {
    $group: {
      _id: "$idcliente",
      totalVentas: { $sum: "$importe" },
      operaciones: { $sum: 1 }
    }
  },
  { $sort: { totalVentas: -1 } },
  { $limit: 10 }
])
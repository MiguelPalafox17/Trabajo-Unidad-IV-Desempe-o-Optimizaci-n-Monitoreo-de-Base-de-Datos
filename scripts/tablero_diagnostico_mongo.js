use ("BDventas")

// Tamaño de base y colección Ventas
db.stats()
db.Ventas.stats()

// Conexiones, contadores operativos, memoria y caché WiredTiger
db.serverStatus().connections
db.serverStatus().opcounters
db.serverStatus().mem
db.serverStatus().wiredTiger.cache

// Operaciones activas en este momento
db.currentOp({ active: true })

// Validación estructural de la colección (bloquea la colección mientras corre; usar solo en laboratorio)
db.runCommand({ validate: "Ventas" })


// Simulacion de consulta lenta

// Activar profiler para registrar operaciones > 10 ms
db.setProfilingLevel(1, { slowms: 10 })

// Ejecutar consulta lenta simulada
db.Ventas.find({
  $expr: {
    $eq: [
      { $dateToString: { format: "%Y-%m", date: "$fecha_venta" } },
      "2026-01"
    ]
  },
  estado: "Pagada"
}).toArray().length

// Inspeccionar las consultas lentas capturadas por el profiler
db.system.profile.find(
  {},
  { command: 1, millis: 1, docsExamined: 1, keysExamined: 1, nreturned: 1 }
).sort({ ts: -1 }).limit(5)

// Restaurar profiler a su estado por defecto (desactivado y slowms en 100 ms)
db.setProfilingLevel(0, { slowms: 100 })
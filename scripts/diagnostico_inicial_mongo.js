use ("BDventas")

// Versión de MongoDB (obligatorio para el registro)
db.version()

// Confirmar total de documentos y muestra de 1 documento
db.Ventas.countDocuments()
db.Ventas.findOne()

// Confirmar índices actuales
db.Ventas.getIndexes()


// Plan de ejecución y estadísticas reales
db.Ventas.find({ idcliente: 1022 }).explain("executionStats")

// Contadores operativos
db.serverStatus().opcounters

// Uso de memoria, caché WiredTiger y conexiones
db.serverStatus().mem
db.serverStatus().wiredTiger.cache
db.serverStatus().connections

// D) Operaciones/sesiones activas en este momento
db.currentOp({ active: true })

// E) Tamaño de la base de datos y de la colección Ventas
db.stats()
db.Ventas.stats()
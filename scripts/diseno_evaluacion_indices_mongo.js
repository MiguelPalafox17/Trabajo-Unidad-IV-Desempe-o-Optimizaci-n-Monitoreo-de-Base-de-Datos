use ("BDventas");

// Búsqueda por cliente SIN índice
db.Ventas.find({ idcliente: 1022 }).explain("executionStats")

// Búsqueda por estado y fecha SIN índice
db.Ventas.find(
  {
    estado: "Pagada",
    fecha_venta: {
      $gte: ISODate("2026-01-01T00:00:00Z"),
      $lt: ISODate("2026-02-01T00:00:00Z")
    }
  },
  { _id: 1, idcliente: 1, fecha_venta: 1, importe: 1 }
).explain("executionStats")

// Inserción de prueba (5,000 documentos) ANTES de crear índices secundarios
const ciudades = ["Culiacan", "Los Mochis", "Guasave", "Guamuchil", "Mazatlan"];
const fechaBase = new Date("2025-01-01T00:00:00Z");
const lotePrueba = [];
for (let i = 1; i <= 5000; i++) {
  lotePrueba.push({
    _id: 50000 + i,
    idcliente: ((i * 73) % 2500) + 1,
    fecha_venta: new Date(fechaBase.getTime() + ((i * 397) % 699) * 86400000),
    importe: Number((120.0 + (((i * 7919) % 148800) / 10.0)).toFixed(2)),
    estado: (i % 10) < 7 ? "Pagada" : "Pendiente",
    ciudad: ciudades[i % 5]
  });
}

let t0 = Date.now();
db.Ventas.insertMany(lotePrueba, { ordered: false });
let t1 = Date.now();
print("Tiempo insertMany SIN índices secundarios (ms):", t1 - t0);

// Limpiar los 5,000 documentos de prueba
db.Ventas.deleteMany({ _id: { $gt: 50000 } });


// Índice simple
db.Ventas.createIndex({ idcliente: 1 }, { name: "idx_ventas_cliente" })

// Índice compuesto
db.Ventas.createIndex({ estado: 1, fecha_venta: -1 }, { name: "idx_ventas_estado_fecha" })

// Repetir búsqueda por cliente CON índice simple
db.Ventas.find({ idcliente: 1022 }).explain("executionStats")

// Repetir búsqueda por estado y fecha CON índice compuesto
db.Ventas.find(
  {
    estado: "Pagada",
    fecha_venta: {
      $gte: ISODate("2026-01-01T00:00:00Z"),
      $lt: ISODate("2026-02-01T00:00:00Z")
    }
  },
  { _id: 1, idcliente: 1, fecha_venta: 1, importe: 1 }
).explain("executionStats")


// Agregar 2 índices adicionales para simular sobre-indexación
db.Ventas.createIndex({ ciudad: 1 }, { name: "idx_ventas_ciudad" })
db.Ventas.createIndex({ importe: 1 }, { name: "idx_ventas_importe" })

// Ver índices y tamaño que ocupa cada uno
db.Ventas.stats().indexSizes

// E) Repetir inserción de 5,000 documentos DESPUÉS de agregar varios índices
let t2 = Date.now();
db.Ventas.insertMany(lotePrueba, { ordered: false });
let t3 = Date.now();
print("Tiempo insertMany CON 4 índices secundarios (ms):", t3 - t2);

// Limpiar documentos de prueba y eliminar índices innecesarios
db.Ventas.deleteMany({ _id: { $gt: 50000 } });
db.Ventas.dropIndex("idx_ventas_ciudad");
db.Ventas.dropIndex("idx_ventas_importe");
db.Ventas.getIndexes()
// Sesion A
use ("BDventas")

db.Ventas.findOne({ _id: 1 })
db.Ventas.updateOne({ _id: 1 }, { $inc: { importe: 100 } })

// Sesion B
use ("BDventas")
db.Ventas.updateOne({ _id: 1 }, { $inc: { importe: 50 } })

// Sesion A
db.Ventas.findOne({ _id: 1 })
db.Ventas.updateOne({ _id: 1 }, { $inc: { importe: -150 } })
db.Ventas.findOne({ _id: 1 })

db.inventario_lab.drop()
db.inventario_lab.insertOne({ _id: 1, producto: "Articulo prueba", stock: 0 })

// Sesion A y B
let t0 = Date.now();
for (let i = 0; i < 500; i++) {
  db.inventario_lab.updateOne({ _id: 1 }, { $inc: { stock: 1 } });
}
print("Cliente completado en (ms):", Date.now() - t0);

// Sesion A
db.inventario_lab.findOne({ _id: 1 })
db.inventario_lab.drop()

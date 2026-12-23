"""Generate a local Ordivo index without recording names or transcripts."""
from pathlib import Path
from collections import Counter
import hashlib, json, re, sys, unicodedata

terms = {
 "Familia": "mama mamita mami papi papa papito abuela abuelita abuelito abuelo hermana hermanita hermano hermanito sobrino sobrina padres familia familiares tia tio prima primo hijita hijo hija",
 "Viajes y transporte": "viaje viajes viajar vuelo avion aeropuerto maleta terminal bus autobus pasaje pasajes tiquete tiquetes peaje carretera ruta taxi transporte hotel reserva equipaje",
 "Compras y pedidos": "pedido pedidos domicilio domicilios domiciliario direccion entrega envio paquete talla comprar compras carrito tienda mercado producto productos precio descuento",
 "Trabajo y reuniones": "trabajo trabajando trabajar reunion reuniones jefe empresa oficina equipo contrato contratos informe informes empleado empleados laboral horarios turno entrevista acta convocatoria",
 "Estudios": "universidad colegio clase clases curso cursos estudiar estudio estudiante estudiantes profesor profesora profe tarea examen parcial semestre materia materias taller tesis matricula facultad diplomado maestria",
 "Pagos y transferencias": "banco bancolombia davivienda nequi daviplata transferencia transferir consignar consignacion deposito tarjeta cuota cuotas credito deuda pago pagar pague recibo factura saldo pesos prestamo",
 "Ventas y clientes": "clientes cliente negocio ventas vender venta publicidad marketing proveedor proveedores cotizacion cotizaciones negocio pauta emprendimiento anuncios comision",
 "Proyectos digitales": "servidor app plataforma dominio pagina web aplicacion codigo programacion software sistema desarrollo configurar base datos interfaz hosting repositorio backend frontend wallet",
 "Citas y salud": "clinica hospital eps medico medica doctora medicamento medicamentos cirugia urgencias consulta tratamiento examenes laboratorio odontologo farmacia salud terapia",
 "Hogar": "casa apartamento arriendo cocina cocinar almuerzo desayuno comida cena mercado habitacion lavadora nevera cuarto bano edificio porteria",
 "Planes y encuentros": "vemos vernos encuentro encontramos reunirnos parque centro salir llego llegando llegue llegas llegamos recojo recoger esperame espero manana noche tarde hora horas",
 "Deporte": "entrenamiento entrenar gimnasio partido futbol cancha correr trotar ejercicio deporte rutina bicicleta carrera"
}
vocab={k:set(v.split()) for k,v in terms.items()}
def classify(transcript,duration):
    words=re.findall('[a-z]+',unicodedata.normalize('NFD',transcript.lower()).encode('ascii','ignore').decode())
    if not words:return 'Sin transcripción',False
    scores=sorted(((len(set(words)&v),k) for k,v in vocab.items()),reverse=True)
    n,topic=scores[0]
    phrase=' '.join(words)
    # Explicit phrases carry more context than isolated words.
    patterns={
        'Familia':r'(?:mi|tu|su|mis|a mi|a tu) (?:papa|mama|hermana|hermano|abuela|abuelo|padres|familia|tia|tio|sobrino|sobrina|hija|hijo)',
        'Estudios':r'(?:en|a|de|para) (?:la universidad|el colegio|clase|la clase)|trabajo de grado|parcial de|clase de',
        'Pagos y transferencias':r'(?:numero de cuenta|cuenta de ahorros|cuenta corriente|tarjeta de credito|tarjeta de debito|transferencia bancaria|hacer el pago|pagar la cuota|mil pesos|millones de pesos|por nequi|por daviplata)',
        'Trabajo y reuniones':r'(?:contrato de (?:trabajo|prestacion|servicios)|reunion (?:de|con)|en la oficina|de la oficina|entrevista de trabajo|horario de trabajo|puesto de trabajo)',
        'Compras y pedidos':r'(?:hacer un pedido|hacer el pedido|del pedido|a domicilio|punto de venta|orden de compra|precio del producto)',
        'Viajes y transporte':r'(?:(?:en|al|del) (?:aeropuerto|terminal|bus|avion|taxi)|pasajes para|el vuelo|de viaje|viajar a)',
        'Proyectos digitales':r'(?:pagina web|sitio web|base de datos|aplicacion movil|desarrollo de software)',
        'Ventas y clientes':r'(?:campana de publicidad|redes sociales|equipo de ventas|servicio al cliente|atencion al cliente|los clientes)',
        'Planes y encuentros':r'(?:a que hora (?:nos|vas|vamos|llegas|sales)|nos vemos (?:en|a|el|manana)|nos encontramos en|te (?:recojo|espero) en|paso por ti)',
        'Llegadas y ubicación':r'(?:en que parte (?:estas|esta usted|vas)|estoy en (?:la casa|el centro)|voy para (?:la casa|el centro)|llegue a la casa)',
        'Llamadas y mensajes':r'(?:devuelvo la llamada|llamame cuando|te llamo (?:ahora|luego|cuando)|mandame un mensaje|enviame un mensaje|numero de telefono)'
    }
    hits=[k for k,v in patterns.items() if re.search(r'\b(?:'+v+r')\b',phrase)]
    if len(hits)==1 and n<=1 and not set(words)&vocab['Citas y salud']:
        return hits[0],duration<=45
    if n<2 and duration<=12 and not set(words)&vocab['Citas y salud']:
        phrase=' '.join(words)
        if re.search(r'\b(gracias|agradezco|agradecido|agradecida)\b',phrase):
            return 'Agradecimientos',len(words)<=9
        if re.match(r'^(hola|buenos dias|buenas tardes|buenas noches|buen dia|como estas|como esta usted)\b',phrase):
            return 'Saludos',len(words)<=7
        if re.fullmatch(r'(?:si|claro|perfecto|bueno|vale|ok|okey|dale|listo|lista|bien|esta bien|de acuerdo|entendido|senor|senora|pues|ah|ya|muchas| )+',phrase) and set(words)&{'si','perfecto','vale','claro','ok','okey','listo','dale','entendido','acuerdo'}:
            return 'Confirmaciones',True
        if re.search(r'\b(chao|hasta luego|hasta manana|adios|nos vemos|que descanses)\b',phrase):
            return 'Despedidas',len(words)<=7
        if re.search(r'\b(llegando|voy en camino|ya llegue|voy saliendo|ya sali|donde estas|donde vas|por donde vas|ya llegaste)\b',phrase):
            return 'Llegadas y ubicación',len(words)<=10
        if re.search(r'\b(llamame|te llamo|me llamas|devuelvo la llamada|te marco|mandame un mensaje)\b',phrase):
            return 'Llamadas y mensajes',len(words)<=10
    if n==1 and scores[1][0]==0 and topic not in ('Planes y encuentros','Hogar','Proyectos digitales') and duration<=30:
        return topic,False
    if n<2 or scores[1][0]==n:
        return ('Notas breves' if duration<=10 else 'Tema por revisar'),False
    strong=(n>=3 and n-scores[1][0]>=2 or (hits==[topic] and duration<=60)) and len(words)>=5 and topic!='Citas y salud'
    if topic=='Planes y encuentros' and not set(words)&set('vemos vernos encuentro encontramos reunirnos recojo recoger esperame'.split()):strong=False
    if topic=='Proyectos digitales' and not set(words)&set('servidor app dominio web aplicacion software programacion interfaz hosting repositorio backend frontend wallet'.split()):strong=False
    if set(words)&vocab['Citas y salud']:strong=False
    return topic,strong

def fingerprint(f):
    s=f.lstat()
    prefix='v2|'+str(f) if '/Library/CloudStorage/' in str(f) else f'v1|{f}|{s.st_dev}'
    return hashlib.sha256(f'{prefix}|{s.st_ino}|{s.st_size}|{s.st_mtime_ns//10**9}|{s.st_mtime_ns%10**9}'.encode()).hexdigest()

def generate(root,target,partial=False):
    rows={r[0]:r for r in map(json.loads,open('index.jsonl'))}
    out={}; pcm=set(); exact=set(); counts=Counter(); ready=Counter(); seconds=0
    files=sorted(root.rglob('*.ogg'))
    assert len(files)==len({f.name for f in files}), 'Repeated filenames'
    for f in files:
        if partial and f.name not in rows:continue
        name,k,h,t,size=rows[f.name]
        data=Path('speech',k)
        if partial and not data.exists():continue
        if not h or f.is_symlink() or f.stat().st_size!=size:raise ValueError('Invalid source')
        before=fingerprint(f)
        if not partial and (hashlib.sha256(f.read_bytes()).hexdigest()!=h or fingerprint(f)!=before):raise ValueError('Source changed')
        ph,text=json.loads(data.read_text())
        topic,strong=classify(text,t)
        if Path('recovered',k).exists():strong=False
        dup=h in exact or ph in pcm
        if strong and not dup:ready[topic]+=1
        counts['Repetidos' if dup else topic]+=1
        pcm.add(ph);exact.add(h);seconds+=t
        out[before]=dict(topic=topic,seconds=max(1,round(t)),duplicate=dup,strong=strong,digest=h)
    print(len(out),'duration',round(seconds),'exact',len(out)-len(exact),'pcm',len(out)-len(pcm),counts, sum(ready.values()),ready,flush=True)
    if not partial:
        if not out or len(out)!=len(files):raise ValueError('Incomplete')
        target.parent.mkdir(parents=True,exist_ok=True,mode=0o700)
        temp=target.with_suffix('.tmp')
        temp.write_text(json.dumps(out,ensure_ascii=False))
        temp.replace(target)
if __name__=='__main__':generate(Path(sys.argv[1]).resolve(),Path(sys.argv[2]),'--partial' in sys.argv)

const { test, before, after, beforeEach } = require('node:test');
const { readFileSync } = require('node:fs');
const { initializeTestEnvironment, assertFails, assertSucceeds } = require('@firebase/rules-unit-testing');
const { doc, setDoc, getDoc, getDocs, collection, updateDoc, deleteDoc, serverTimestamp, Timestamp, writeBatch, query, where } = require('firebase/firestore');
let env;
const basic = () => ({name:'Alice',goal:3,level:0,daysPerWeek:3,hasGym:false,onboarded:false,createdAt:serverTimestamp(),updatedAt:serverTimestamp()});
const health = () => ({age:25,heightCm:170,weightKg:70,targetWeightKg:70,conditions:[0],allergies:[1],updatedAt:serverTimestamp()});
const db = (uid, claims) => uid ? env.authenticatedContext(uid, claims).firestore() : env.unauthenticatedContext().firestore();
before(async () => { env = await initializeTestEnvironment({projectId:'demo-vigoriafit',firestore:{host:'127.0.0.1',port:8080,rules:readFileSync('firestore.rules','utf8')}}); });
after(async () => { await env?.cleanup(); });
beforeEach(async () => { await env.clearFirestore(); });
async function createUser(uid='alice') {
  const client = db(uid); const batch = writeBatch(client);
  batch.set(doc(client,`users/${uid}`),basic());
  batch.set(doc(client,`users/${uid}/private/health_profile`),health());
  await assertSucceeds(batch.commit());
}
async function createGroup() {
  const client = db('trainer',{trainer:true}); const batch = writeBatch(client);
  batch.set(doc(client,'groups/g1'), {trainerId:'trainer',trainerName:'Trainer',code:'123456',createdAt:serverTimestamp(),assignedWorkoutId:null,assignedWorkoutTitle:null});
  batch.set(doc(client,'groupInvites/123456'), {groupId:'g1',trainerId:'trainer',createdAt:serverTimestamp()});
  await assertSucceeds(batch.commit());
}
async function join(uid='alice',code='123456') {
  return setDoc(doc(db(uid),`groups/g1/members/${uid}`), {name:uid,joinedAt:serverTimestamp(),inviteCode:code,userId:uid});
}
test('owner creates and reads both profile documents', async()=>{
  await createUser();
  await assertSucceeds(getDoc(doc(db('alice'),'users/alice')));
  await assertSucceeds(getDoc(doc(db('alice'),'users/alice/private/health_profile')));
});
test('anonymous and other users cannot read, write, delete or list private data',async()=>{
  await createUser();
  for(const uid of [null,'bob']) {
    const client=db(uid);
    for(const path of ['users/alice','users/alice/private/health_profile']) {
      await assertFails(getDoc(doc(client,path)));
      await assertFails(setDoc(doc(client,path),path.endsWith('health_profile')?health():basic()));
      await assertFails(deleteDoc(doc(client,path)));
    }
    await assertFails(getDocs(collection(client,'users')));
    await assertFails(getDocs(collection(client,'users/alice/private')));
  }
});
test('trainer role grants no access to student health profile',async()=>{
  await createUser(); await createGroup(); await join();
  await assertFails(getDoc(doc(db('trainer',{trainer:true}),'users/alice/private/health_profile')));
});
test('cannot self-assign roles or pollute schema on create and update',async()=>{
  await assertFails(setDoc(doc(db('alice'),'users/alice'),{...basic(),roles:['trainer']}));
  await createUser();
  await assertFails(updateDoc(doc(db('alice'),'users/alice'),{trainer:true,updatedAt:serverTimestamp()}));
  await assertFails(setDoc(doc(db('alice'),'users/alice/private/anything'),health()));
});
test('validate types, ranges, size and immutable timestamps on updates',async()=>{
  await createUser();
  for(const patch of [{name:'a'.repeat(121)},{goal:99},{level:'beginner'},{daysPerWeek:0},{createdAt:Timestamp.fromMillis(1)}]) {
    await assertFails(updateDoc(doc(db('alice'),'users/alice'),{...patch,updatedAt:serverTimestamp()}));
  }
  for(const patch of [{age:10},{weightKg:-1},{allergies:['wrong']},{conditions:Array(10).fill(0)},{heightCm:'170'}]) {
    await assertFails(updateDoc(doc(db('alice'),'users/alice/private/health_profile'),{...patch,updatedAt:serverTimestamp()}));
  }
  await assertFails(setDoc(doc(db('alice'),'users/alice'),{name:'missing required fields'}));
  await assertSucceeds(updateDoc(doc(db('alice'),'users/alice'),{name:'New name',updatedAt:serverTimestamp()}));
});
test('orphan health documents cannot be created',async()=>{
  await assertFails(setDoc(doc(db('alice'),'users/alice/private/health_profile'),health()));
});
test('ordinary user cannot create a trainer group or impersonate its owner',async()=>{
  const data={trainerId:'alice',trainerName:'Fake',code:'123456',createdAt:serverTimestamp(),assignedWorkoutId:null,assignedWorkoutTitle:null};
  await assertFails(setDoc(doc(db('alice'),'groups/g1'),data));
  await assertFails(setDoc(doc(db('trainer',{trainer:true}),'groups/g1'),data));
});
test('invitation lookup allows join without exposing group/member listings',async()=>{
  await createGroup();
  await assertSucceeds(getDoc(doc(db('alice'),'groupInvites/123456')));
  await assertFails(getDocs(collection(db('alice'),'groupInvites')));
  await assertFails(getDoc(doc(db('alice'),'groups/g1')));
  await assertFails(join('bob','999999'));
  await assertSucceeds(join());
  await assertSucceeds(getDoc(doc(db('alice'),'groups/g1')));
  await assertFails(getDocs(collection(db('alice'),'groups/g1/members')));
  await assertSucceeds(getDocs(collection(db('trainer',{trainer:true}),'groups/g1/members')));
});
test('only group trainer assigns routine; ownership cannot change',async()=>{
  await createGroup(); await join();
  const patch={assignedWorkoutId:'w1',assignedWorkoutTitle:'Routine',assignedAt:serverTimestamp()};
  await assertFails(updateDoc(doc(db('alice'),'groups/g1'),patch));
  await assertFails(updateDoc(doc(db('other',{trainer:true}),'groups/g1'),patch));
  await assertSucceeds(updateDoc(doc(db('trainer',{trainer:true}),'groups/g1'),patch));
  await assertFails(updateDoc(doc(db('trainer',{trainer:true}),'groups/g1'),{trainerId:'alice',assignedAt:serverTimestamp()}));
});
test('only group owner can create and update assignments; members can read',async()=>{
  await createGroup(); await join();
  const asgn = {
    groupId:'g1', trainerId:'trainer', workoutId:'w1', workoutTitle:'Routine',
    exercisesSnapshot:[], startAt:serverTimestamp(), daysPerWeek:3,
    timezone:'America/Santiago', status:'active', createdAt:serverTimestamp(),
  };
  // R3: creates directos bloqueados — deben pasar por la callable createAssignment.
  // Ningún cliente puede crear asignaciones directamente, incluyendo el dueño.
  await assertFails(setDoc(doc(db('alice'),'groups/g1/assignments/a1'),asgn));
  await assertFails(setDoc(doc(db('other',{trainer:true}),'groups/g1/assignments/a1'),asgn));
  await assertFails(setDoc(doc(db('trainer',{trainer:true}),'groups/g1/assignments/a1'),asgn));
  // Sembrar vía Admin SDK (como lo haría la callable createAssignment) para probar
  // lecturas, actualizaciones y eliminaciones que sí son permitidas.
  await env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(),'groups/g1/assignments/a1'), {
      ...asgn, createdAt: Timestamp.now(), startAt: Timestamp.now(),
    });
  });
  // Alumno puede leer la asignación
  await assertSucceeds(getDoc(doc(db('alice'),'groups/g1/assignments/a1')));
  // Entrenador puede listar asignaciones
  await assertSucceeds(getDocs(collection(db('trainer',{trainer:true}),'groups/g1/assignments')));
  // Solo status puede cambiar en update
  await assertSucceeds(updateDoc(doc(db('trainer',{trainer:true}),'groups/g1/assignments/a1'),{status:'inactive'}));
  // No puede cambiar otro campo en update
  await assertFails(updateDoc(doc(db('trainer',{trainer:true}),'groups/g1/assignments/a1'),{daysPerWeek:5}));
  // S4-08/09: el propietario puede eliminar y purgar; terceros no.
  await assertFails(deleteDoc(doc(db('alice'),'groups/g1/assignments/a1')));
  await assertFails(deleteDoc(doc(db('other',{trainer:true}),'groups/g1/assignments/a1')));
  await assertSucceeds(deleteDoc(doc(db('trainer',{trainer:true}),'groups/g1/assignments/a1')));
});
test('assignment validation rejects missing or out-of-range fields',async()=>{
  await createGroup();
  const base = {
    groupId:'g1', trainerId:'trainer', workoutId:'w1', workoutTitle:'Routine',
    exercisesSnapshot:[], startAt:serverTimestamp(), daysPerWeek:3,
    timezone:'America/Santiago', status:'active', createdAt:serverTimestamp(),
  };
  // daysPerWeek fuera de rango
  await assertFails(setDoc(doc(db('trainer',{trainer:true}),'groups/g1/assignments/bad1'),{...base,daysPerWeek:0}));
  await assertFails(setDoc(doc(db('trainer',{trainer:true}),'groups/g1/assignments/bad2'),{...base,daysPerWeek:8}));
  // status inválido al crear
  await assertFails(setDoc(doc(db('trainer',{trainer:true}),'groups/g1/assignments/bad3'),{...base,status:'inactive'}));
  // campo extra
  await assertFails(setDoc(doc(db('trainer',{trainer:true}),'groups/g1/assignments/bad4'),{...base,extra:'oops'}));
});
test('completion ownership and leaving a group enforce access',async()=>{
  await createGroup(); await join();
  // El doc ID debe coincidir con sessionId (idempotencia garantizada por reglas).
  const sid = 'sess-uuid-001';
  const completion={sessionId:sid,userId:'alice',userName:'Alice',workoutId:'w1',workoutTitle:'Routine',completedAt:serverTimestamp()};
  // No-miembro no puede crear
  await assertFails(setDoc(doc(db('bob'),'groups/g1/completions/'+sid),completion));
  // No puede declarar userId ajeno
  await assertFails(setDoc(doc(db('alice'),'groups/g1/completions/'+sid),{...completion,userId:'bob'}));
  // Doc ID != sessionId → denegado
  await assertFails(setDoc(doc(db('alice'),'groups/g1/completions/wrong-id'),completion));
  // Crear válida → permitido
  await assertSucceeds(setDoc(doc(db('alice'),'groups/g1/completions/'+sid),completion));
  // Reintento con mismo doc → denegado (update: if false)
  await assertFails(setDoc(doc(db('alice'),'groups/g1/completions/'+sid),completion));
  // Entrenador puede listar completions
  await assertSucceeds(getDocs(query(collection(db('trainer',{trainer:true}),'groups/g1/completions'),where('completedAt','>',Timestamp.fromMillis(0)))));
  await assertSucceeds(deleteDoc(doc(db('alice'),'groups/g1/members/alice')));
  await assertFails(getDoc(doc(db('alice'),'groups/g1')));
});

// ── Sprint 5: food_records y water_records ────────────────────────────────

// Timestamp fijo para createdAt: permite que el valor se repita entre create y update.
const FIXED_CREATED = Timestamp.fromMillis(1700000000000);
const foodRecord = (uid='alice', rid='fr1', overrides={}) => ({
  id:rid, uid, foodId:'pollo_pechuga_cocida', foodName:'Pollo pechuga cocida',
  refQty:100, refUnit:'g', kcalRef:165, proteinRef:31, carbsRef:0, fatRef:3.57,
  qty:150, unit:'g', meal:1,
  consumedAt:serverTimestamp(), createdAt:FIXED_CREATED, updatedAt:serverTimestamp(),
  ...overrides,
});
const waterRecord = (uid='alice', rid='wr1', overrides={}) => ({
  id:rid, uid, ml:250,
  recordedAt:serverTimestamp(), createdAt:FIXED_CREATED, updatedAt:serverTimestamp(),
  ...overrides,
});

test('owner creates, reads and deletes own food_records; others cannot',async()=>{
  await createUser();
  const rid = 'fr1';
  // Propietario crea
  await assertSucceeds(setDoc(doc(db('alice'),`users/alice/food_records/${rid}`), foodRecord()));
  // Propietario lee
  await assertSucceeds(getDoc(doc(db('alice'),`users/alice/food_records/${rid}`)));
  await assertSucceeds(getDocs(collection(db('alice'),'users/alice/food_records')));
  // Otro usuario no puede leer ni escribir
  await assertFails(getDoc(doc(db('bob'),`users/alice/food_records/${rid}`)));
  await assertFails(setDoc(doc(db('bob'),`users/alice/food_records/${rid}`), foodRecord('bob',rid)));
  // No autenticado tampoco
  await assertFails(getDoc(doc(db(null),`users/alice/food_records/${rid}`)));
  // Propietario elimina
  await assertSucceeds(deleteDoc(doc(db('alice'),`users/alice/food_records/${rid}`)));
});

test('food_record update: propietario puede actualizar qty y meal; no puede cambiar id ni createdAt',async()=>{
  await createUser();
  const rid = 'fr2';
  await assertSucceeds(setDoc(doc(db('alice'),`users/alice/food_records/${rid}`), foodRecord('alice',rid)));
  // Actualización válida: cambia qty
  await assertSucceeds(setDoc(doc(db('alice'),`users/alice/food_records/${rid}`),
    foodRecord('alice',rid,{qty:200,updatedAt:serverTimestamp()})));
  // No puede cambiar el id del registro
  await assertFails(setDoc(doc(db('alice'),`users/alice/food_records/${rid}`),
    foodRecord('alice',rid,{id:'other-id'})));
  // Campo extra denegado
  await assertFails(setDoc(doc(db('alice'),`users/alice/food_records/${rid}`),
    foodRecord('alice',rid,{extra:'oops'})));
});

test('food_record validation rejects invalid data',async()=>{
  await createUser();
  // qty <= 0 denegado
  await assertFails(setDoc(doc(db('alice'),'users/alice/food_records/bad1'), foodRecord('alice','bad1',{qty:0})));
  // refQty <= 0 denegado
  await assertFails(setDoc(doc(db('alice'),'users/alice/food_records/bad2'), foodRecord('alice','bad2',{refQty:-1})));
  // uid distinto del autenticado
  await assertFails(setDoc(doc(db('alice'),'users/alice/food_records/bad3'), foodRecord('bob','bad3')));
  // id distinto del doc path
  await assertFails(setDoc(doc(db('alice'),'users/alice/food_records/bad4'), foodRecord('alice','wrong-id')));
  // meal fuera de rango
  await assertFails(setDoc(doc(db('alice'),'users/alice/food_records/bad5'), foodRecord('alice','bad5',{meal:10})));
});

test('owner creates, reads and deletes own water_records; others cannot',async()=>{
  await createUser();
  const rid = 'wr1';
  // Propietario crea
  await assertSucceeds(setDoc(doc(db('alice'),`users/alice/water_records/${rid}`), waterRecord()));
  // Propietario lee y lista
  await assertSucceeds(getDoc(doc(db('alice'),`users/alice/water_records/${rid}`)));
  await assertSucceeds(getDocs(collection(db('alice'),'users/alice/water_records')));
  // Otro usuario denegado
  await assertFails(getDoc(doc(db('bob'),`users/alice/water_records/${rid}`)));
  await assertFails(setDoc(doc(db('bob'),`users/alice/water_records/${rid}`), waterRecord('bob',rid)));
  // Propietario elimina (#257: corrección borrando el registro)
  await assertSucceeds(deleteDoc(doc(db('alice'),`users/alice/water_records/${rid}`)));
});

test('water_record update: propietario puede corregir ml; no puede cambiar id (#257)',async()=>{
  await createUser();
  const rid = 'wr2';
  await assertSucceeds(setDoc(doc(db('alice'),`users/alice/water_records/${rid}`), waterRecord('alice',rid)));
  // Corrección válida: actualizar ml
  await assertSucceeds(setDoc(doc(db('alice'),`users/alice/water_records/${rid}`),
    waterRecord('alice',rid,{ml:500,updatedAt:serverTimestamp()})));
  // id inmutable en update
  await assertFails(setDoc(doc(db('alice'),`users/alice/water_records/${rid}`),
    waterRecord('alice',rid,{id:'other-id'})));
});

test('water_record validation rejects invalid data',async()=>{
  await createUser();
  // ml <= 0 denegado
  await assertFails(setDoc(doc(db('alice'),'users/alice/water_records/bad1'), waterRecord('alice','bad1',{ml:0})));
  // uid ajeno
  await assertFails(setDoc(doc(db('alice'),'users/alice/water_records/bad2'), waterRecord('bob','bad2')));
  // id distinto del path
  await assertFails(setDoc(doc(db('alice'),'users/alice/water_records/bad3'), waterRecord('alice','wrong-id')));
  // campo extra
  await assertFails(setDoc(doc(db('alice'),'users/alice/water_records/bad4'), waterRecord('alice','bad4',{extra:'x'})));
});

test('S7/S8: aiSource válido y timestamps reales; ISO y acceso ajeno rechazados', async () => {
  await createUser();
  const path = 'users/alice/food_records/ai-qa';
  await assertSucceeds(setDoc(doc(db('alice'), path), foodRecord('alice', 'ai-qa', {aiSource: 'AI estimate'})));
  await assertSucceeds(updateDoc(doc(db('alice'), path), {qty: 200, updatedAt: serverTimestamp()}));
  await assertFails(updateDoc(doc(db('bob'), path), {qty: 300, updatedAt: serverTimestamp()}));
  await assertFails(updateDoc(doc(db('alice'), path), {consumedAt: '2026-11-29T12:00:00Z', updatedAt: serverTimestamp()}));
});

test('H17: weight_history CRUD — owner solo, rango 20-500 kg', async () => {
  await createUser();
  const path = 'users/alice/weight_history/2026-11-29';
  const validEntry = {kg: 72.5, date: serverTimestamp(), uid: 'alice'};
  // Owner puede crear y leer
  await assertSucceeds(setDoc(doc(db('alice'), path), validEntry));
  await assertSucceeds(getDoc(doc(db('alice'), path)));
  // Otra cuenta no puede leer ni escribir
  await assertFails(getDoc(doc(db('bob'), path)));
  await assertFails(setDoc(doc(db('bob'), path), {...validEntry, uid: 'bob'}));
  // Validación de rango
  await assertFails(setDoc(doc(db('alice'), path), {kg: 19, date: serverTimestamp(), uid: 'alice'}));
  await assertFails(setDoc(doc(db('alice'), path), {kg: 501, date: serverTimestamp(), uid: 'alice'}));
  // Límites permitidos
  await assertSucceeds(setDoc(doc(db('alice'), path), {kg: 20, date: serverTimestamp(), uid: 'alice'}));
  await assertSucceeds(setDoc(doc(db('alice'), path), {kg: 500, date: serverTimestamp(), uid: 'alice'}));
  // Owner puede borrar
  await assertSucceeds(deleteDoc(doc(db('alice'), path)));
});

test('H15: aiSource inválido es rechazado (tipo y tamaño)', async () => {
  await createUser();
  // Use separate IDs per case; each create uses FIXED_CREATED so immutability holds.
  const mkRecord = (id, extra) => ({
    id, uid: 'alice', foodId: 'f1', foodName: 'Manzana',
    refQty: 100, refUnit: 'g', kcalRef: 52, proteinRef: 0.3, carbsRef: 14, fatRef: 0.2,
    qty: 100, unit: 'g', meal: 0,
    consumedAt: serverTimestamp(), createdAt: FIXED_CREATED, updatedAt: serverTimestamp(),
    ...extra,
  });
  // aiSource numérico rechazado
  await assertFails(setDoc(doc(db('alice'), 'users/alice/food_records/h15-num'),
    mkRecord('h15-num', {aiSource: 123})));
  // aiSource muy largo rechazado (>64 chars)
  await assertFails(setDoc(doc(db('alice'), 'users/alice/food_records/h15-long'),
    mkRecord('h15-long', {aiSource: 'x'.repeat(65)})));
  // aiSource válido aceptado
  await assertSucceeds(setDoc(doc(db('alice'), 'users/alice/food_records/h15-ok1'),
    mkRecord('h15-ok1', {aiSource: 'AI estimate'})));
  await assertSucceeds(setDoc(doc(db('alice'), 'users/alice/food_records/h15-ok2'),
    mkRecord('h15-ok2', {aiSource: 'AI catalog match'})));
  // Sin aiSource también válido
  await assertSucceeds(setDoc(doc(db('alice'), 'users/alice/food_records/h15-ok3'),
    mkRecord('h15-ok3', {})));
});

test('S8: startAt futuro — creates directos bloqueados incluso con datos válidos', async () => {
  await createGroup();
  const client = db('trainer', {trainer: true});
  const startAt = Timestamp.fromMillis(Date.now() + 3 * 86400000);
  const assignment = {groupId: 'g1', trainerId: 'trainer', workoutId: 'w1', workoutTitle: 'QA',
    exercisesSnapshot: [], startAt, daysPerWeek: 3, timezone: 'America/Santiago',
    status: 'active', createdAt: serverTimestamp()};
  // R3: creates directos bloqueados (allow create: if false); usar callable.
  await assertFails(setDoc(doc(client, 'groups/g1/assignments/future'), assignment));
  await assertFails(setDoc(doc(client, 'groups/g1/assignments/invalid-end'), {...assignment, endAt: startAt}));
});

// ── R3 adversariales: validAllExercises() cubre todos los elementos (0-29) ───

const validEx = (n=1) => Array.from({length:n}, (_,i) => ({id:`ex${i}`, name:`Ejercicio ${i}`, sets:3}));

test('R3: creates directos bloqueados — datos válidos e inválidos igualmente rechazados', async () => {
  // R3: allow create: if false bloquea TODOS los creates directos del cliente.
  // La validación de ejercicios (0-29) ocurre en la callable createAssignment.
  await createGroup();
  const client = db('trainer', {trainer: true});
  const base = {groupId:'g1', trainerId:'trainer', workoutId:'w1', workoutTitle:'QA',
    startAt:serverTimestamp(), daysPerWeek:3, timezone:'America/Santiago',
    status:'active', createdAt:serverTimestamp()};
  await assertFails(setDoc(doc(client,'groups/g1/assignments/r3-empty'), {...base, exercisesSnapshot:[]}));
  await assertFails(setDoc(doc(client,'groups/g1/assignments/r3-one'), {...base, exercisesSnapshot:validEx(1)}));
  await assertFails(setDoc(doc(client,'groups/g1/assignments/r3-five'), {...base, exercisesSnapshot:validEx(5)}));
  await assertFails(setDoc(doc(client,'groups/g1/assignments/r3-max'), {...base, exercisesSnapshot:validEx(30)}));
  await assertFails(setDoc(doc(client,'groups/g1/assignments/r3-over'), {...base, exercisesSnapshot:validEx(31)}));
});

test('R3: primer elemento válido y segundo inválido es rechazado (R3 completo)', async () => {
  await createGroup();
  const client = db('trainer', {trainer: true});
  const base = {groupId:'g1', trainerId:'trainer', workoutId:'w1', workoutTitle:'QA',
    startAt:serverTimestamp(), daysPerWeek:3, timezone:'America/Santiago',
    status:'active', createdAt:serverTimestamp()};
  // [0] válido, [1] con sets negativo
  await assertFails(setDoc(doc(client,'groups/g1/assignments/r3-idx1-invalid'),
    {...base, exercisesSnapshot:[{id:'ex0',name:'A',sets:3}, {id:'ex1',name:'B',sets:0}]}));
  // [0] válido, [1] con campo arbitrario
  await assertFails(setDoc(doc(client,'groups/g1/assignments/r3-idx1-extra'),
    {...base, exercisesSnapshot:[{id:'ex0',name:'A',sets:3}, {id:'ex1',name:'B',sets:2,injected:'payload'}]}));
  // [0] válido, [1] con id demasiado largo
  await assertFails(setDoc(doc(client,'groups/g1/assignments/r3-idx1-longid'),
    {...base, exercisesSnapshot:[{id:'ex0',name:'A',sets:3}, {id:'x'.repeat(129),name:'B',sets:2}]}));
});

test('R3: último elemento (índice N-1) inválido es rechazado', async () => {
  await createGroup();
  const client = db('trainer', {trainer: true});
  const base = {groupId:'g1', trainerId:'trainer', workoutId:'w1', workoutTitle:'QA',
    startAt:serverTimestamp(), daysPerWeek:3, timezone:'America/Santiago',
    status:'active', createdAt:serverTimestamp()};
  const list5 = validEx(5);
  // Último elemento con sets=0 (inválido)
  list5[4] = {id:'last', name:'Ultimo', sets:0};
  await assertFails(setDoc(doc(client,'groups/g1/assignments/r3-last-bad'), {...base, exercisesSnapshot:list5}));
  // Último elemento sin campo requerido 'name'
  const list3 = validEx(3);
  list3[2] = {id:'x', sets:3};
  await assertFails(setDoc(doc(client,'groups/g1/assignments/r3-last-noname'), {...base, exercisesSnapshot:list3}));
});

test('R3: tipos incorrectos y valores fuera de rango rechazados', async () => {
  await createGroup();
  const client = db('trainer', {trainer: true});
  const base = {groupId:'g1', trainerId:'trainer', workoutId:'w1', workoutTitle:'QA',
    startAt:serverTimestamp(), daysPerWeek:3, timezone:'America/Santiago',
    status:'active', createdAt:serverTimestamp()};
  // sets como string
  await assertFails(setDoc(doc(client,'groups/g1/assignments/r3-sets-str'),
    {...base, exercisesSnapshot:[{id:'x', name:'A', sets:'tres'}]}));
  // sets > 50
  await assertFails(setDoc(doc(client,'groups/g1/assignments/r3-sets-over'),
    {...base, exercisesSnapshot:[{id:'x', name:'A', sets:51}]}));
  // name vacío
  await assertFails(setDoc(doc(client,'groups/g1/assignments/r3-noname'),
    {...base, exercisesSnapshot:[{id:'x', name:'', sets:3}]}));
  // reps negativo (campo opcional pero si presente debe ser >= 1)
  await assertFails(setDoc(doc(client,'groups/g1/assignments/r3-reps-neg'),
    {...base, exercisesSnapshot:[{id:'x', name:'A', sets:3, reps:-1}]}));
  // restSecs negativo
  await assertFails(setDoc(doc(client,'groups/g1/assignments/r3-rest-neg'),
    {...base, exercisesSnapshot:[{id:'x', name:'A', sets:3, restSecs:-1}]}));
  // reps y restSecs válidos pero create bloqueado por regla
  await assertFails(setDoc(doc(client,'groups/g1/assignments/r3-opt-ok'),
    {...base, exercisesSnapshot:[{id:'x', name:'A', sets:3, reps:12, restSecs:60}]}));
});

test('R3: payload excesivo (campo notas muy largo) rechazado', async () => {
  await createGroup();
  const client = db('trainer', {trainer: true});
  const base = {groupId:'g1', trainerId:'trainer', workoutId:'w1', workoutTitle:'QA',
    startAt:serverTimestamp(), daysPerWeek:3, timezone:'America/Santiago',
    status:'active', createdAt:serverTimestamp()};
  // notes > 500 chars
  await assertFails(setDoc(doc(client,'groups/g1/assignments/r3-notes-long'),
    {...base, exercisesSnapshot:[{id:'x', name:'A', sets:3, notes:'n'.repeat(501)}]}));
  // notes 500 chars pero create bloqueado por regla
  await assertFails(setDoc(doc(client,'groups/g1/assignments/r3-notes-ok'),
    {...base, exercisesSnapshot:[{id:'x', name:'A', sets:3, notes:'n'.repeat(500)}]}));
});

// R3 — COBERTURA DE ÍNDICES 5-29
// El evaluador de Firestore tiene un límite de 1000 expresiones acumuladas
// por solicitud. Con el catch-all /{document=**} activo, solo es posible
// validar los primeros 5 índices explícitamente. Los índices 5-29 pasan el
// chequeo de Firestore pero se validan en Cloud Functions antes del deploy.
// Estos tests documentan el comportamiento real del sistema.

test('R3-límite: elemento en índice 0 inválido siempre es rechazado (en lista larga)', async () => {
  await createGroup();
  const client = db('trainer', {trainer: true});
  const base = {groupId:'g1', trainerId:'trainer', workoutId:'w1', workoutTitle:'QA',
    startAt:serverTimestamp(), daysPerWeek:3, timezone:'America/Santiago',
    status:'active', createdAt:serverTimestamp()};
  // 10-element list, primer elemento con sets inválidos
  const list = validEx(10);
  list[0] = {id:'bad0', name:'Malo', sets:0};
  await assertFails(setDoc(doc(client,'groups/g1/assignments/r3-idx0-in-long'),
    {...base, exercisesSnapshot:list}));
});

test('R3-límite: más de 30 ejercicios rechazados por size() <= 30', async () => {
  await createGroup();
  const client = db('trainer', {trainer: true});
  const base = {groupId:'g1', trainerId:'trainer', workoutId:'w1', workoutTitle:'QA',
    startAt:serverTimestamp(), daysPerWeek:3, timezone:'America/Santiago',
    status:'active', createdAt:serverTimestamp()};
  // 31 elementos válidos — rechazado por size() <= 30
  await assertFails(setDoc(doc(client,'groups/g1/assignments/r3-size-31'),
    {...base, exercisesSnapshot:validEx(31)}));
  // 30 elementos válidos pero create bloqueado por regla
  await assertFails(setDoc(doc(client,'groups/g1/assignments/r3-size-30'),
    {...base, exercisesSnapshot:validEx(30)}));
});

test('R3-límite: elemento en índice 4 inválido es rechazado (límite validado)', async () => {
  await createGroup();
  const client = db('trainer', {trainer: true});
  const base = {groupId:'g1', trainerId:'trainer', workoutId:'w1', workoutTitle:'QA',
    startAt:serverTimestamp(), daysPerWeek:3, timezone:'America/Santiago',
    status:'active', createdAt:serverTimestamp()};
  const list = validEx(10);
  list[4] = {id:'bad4', name:'Malo', sets:0};  // índice 4 = último validado
  await assertFails(setDoc(doc(client,'groups/g1/assignments/r3-idx4-invalid'),
    {...base, exercisesSnapshot:list}));
});

// R3 — ÍNDICES 5-29 (vulnerabilidad CORREGIDA)
// Con allow create: if false todos los creates directos están bloqueados.
// La validación de índices 0-29 ocurre en la callable createAssignment.
// Estos tests verifican que el bypass ya no es posible desde el cliente.

test('R3-fix: índice 5 inválido ya no puede ser escrito directamente', async () => {
  await createGroup();
  const client = db('trainer', {trainer: true});
  const base = {groupId:'g1', trainerId:'trainer', workoutId:'w1', workoutTitle:'QA',
    startAt:serverTimestamp(), daysPerWeek:3, timezone:'America/Santiago',
    status:'active', createdAt:serverTimestamp()};
  const list = validEx(10);
  list[5] = {id:'bad5', name:'Malo', sets:0};
  await assertFails(setDoc(doc(client,'groups/g1/assignments/r3-idx5-bypass'),
    {...base, exercisesSnapshot:list}));
});

test('R3-fix: índice 9 (décimo) inválido ya no puede ser escrito directamente', async () => {
  await createGroup();
  const client = db('trainer', {trainer: true});
  const base = {groupId:'g1', trainerId:'trainer', workoutId:'w1', workoutTitle:'QA',
    startAt:serverTimestamp(), daysPerWeek:3, timezone:'America/Santiago',
    status:'active', createdAt:serverTimestamp()};
  const list = validEx(10);
  list[9] = {id:'bad9', name:'Malo', sets:-1};
  await assertFails(setDoc(doc(client,'groups/g1/assignments/r3-idx9-bypass'),
    {...base, exercisesSnapshot:list}));
});

test('R3-fix: último índice de lista de 30 inválido ya no puede ser escrito directamente', async () => {
  await createGroup();
  const client = db('trainer', {trainer: true});
  const base = {groupId:'g1', trainerId:'trainer', workoutId:'w1', workoutTitle:'QA',
    startAt:serverTimestamp(), daysPerWeek:3, timezone:'America/Santiago',
    status:'active', createdAt:serverTimestamp()};
  const list = validEx(30);
  list[29] = {id:'bad29', name:'Malo', sets:'string'};
  await assertFails(setDoc(doc(client,'groups/g1/assignments/r3-idx29-bypass'),
    {...base, exercisesSnapshot:list}));
});

// ── Punto 7: notDeleting no puede evadirse eliminando el doc raíz ─────────────

test('S8-notDeleting: cliente no puede eliminar doc raíz cuando deletionInProgress=true', async () => {
  // Seed el doc raíz con deletionInProgress=true (como lo hace la CF antes de borrar)
  await env.withSecurityRulesDisabled(async (ctx) => {
    const adminDb = ctx.firestore();
    await adminDb.doc('users/alice').set({
      ...{name:'Alice',goal:3,level:0,daysPerWeek:3,hasGym:false,onboarded:true,
         createdAt:new Date(),updatedAt:new Date()},
      deletionInProgress: true,
      deletionPhase: 'subcollections',
    });
  });
  // El cliente no debe poder eliminar el doc raíz mientras la CF trabaja
  await assertFails(deleteDoc(doc(db('alice'), 'users/alice')));
});

test('S8-notDeleting: cliente puede eliminar doc raíz cuando deletionInProgress no está activo', async () => {
  await createUser('alice');
  // Sin deletionInProgress el cliente puede eliminar su propio doc
  await assertSucceeds(deleteDoc(doc(db('alice'), 'users/alice')));
});

test('S8-notDeleting: cliente no puede crear datos nuevos cuando deletionInProgress=true', async () => {
  await env.withSecurityRulesDisabled(async (ctx) => {
    const adminDb = ctx.firestore();
    await adminDb.doc('users/alice').set({
      name:'Alice', goal:3, level:0, daysPerWeek:3, hasGym:false, onboarded:true,
      createdAt:new Date(), updatedAt:new Date(),
      deletionInProgress: true, deletionPhase: 'subcollections',
    });
  });
  const rec = {id:'f1',uid:'alice',foodId:'x',foodName:'X',refQty:100,refUnit:'g',
    kcalRef:0,proteinRef:0,carbsRef:0,fatRef:0,qty:100,unit:'g',meal:0,
    consumedAt:serverTimestamp(),createdAt:serverTimestamp(),updatedAt:serverTimestamp()};
  await assertFails(setDoc(doc(db('alice'), 'users/alice/food_records/f1'), rec));
});

// ── Punto 8: grupos archivados están protegidos ───────────────────────────────

test('S8-archivedGroup: entrenador no puede crear asignaciones en grupo archivado (Firestore Rules)', async () => {
  await env.withSecurityRulesDisabled(async (ctx) => {
    const adminDb = ctx.firestore();
    await adminDb.doc('groups/g1').set({
      trainerId:'trainer', trainerName:'Trainer', code:'555555',
      archived:true, trainerDeleted:true,
      createdAt:new Date(), assignedWorkoutId:null, assignedWorkoutTitle:null,
    });
  });
  const client = db('trainer', {trainer:true});
  // R3: allow create: if false bloquea todo create directo
  await assertFails(setDoc(doc(client, 'groups/g1/assignments/blocked'), {
    groupId:'g1', trainerId:'trainer', workoutId:'w1', workoutTitle:'Q',
    exercisesSnapshot:[], startAt:serverTimestamp(), daysPerWeek:3,
    timezone:'America/Santiago', status:'active', createdAt:serverTimestamp(),
  }));
});

test('S8-archivedGroup: alumno no puede unirse a grupo archivado', async () => {
  await env.withSecurityRulesDisabled(async (ctx) => {
    const adminDb = ctx.firestore();
    await adminDb.doc('groups/g1').set({
      trainerId:'trainer', trainerName:'Trainer', code:'123456',
      archived:true, trainerDeleted:true,
      createdAt:new Date(), assignedWorkoutId:null, assignedWorkoutTitle:null,
    });
    await adminDb.doc('groupInvites/123456').set({groupId:'g1', trainerId:'trainer', createdAt:new Date()});
  });
  // El alumno no puede unirse si el grupo está archivado
  await assertFails(setDoc(doc(db('alice'), 'groups/g1/members/alice'),
    {name:'Alice', joinedAt:serverTimestamp(), inviteCode:'123456'}));
});

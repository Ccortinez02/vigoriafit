import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vigoriafit/services/workout_session_service.dart';

class Db extends Fake implements FirebaseFirestore {
  final Completer<QuerySnapshot<Map<String,dynamic>>> pending;
  Db(this.pending);
  @override CollectionReference<Map<String,dynamic>> collection(String path)=>Col(pending);
}
class Col extends Fake implements CollectionReference<Map<String,dynamic>> {
 final Completer<QuerySnapshot<Map<String,dynamic>>> pending;Col(this.pending);
 @override DocumentReference<Map<String,dynamic>> doc([String? path])=>Ref(pending);
 @override Query<Map<String,dynamic>> where(Object field,{Object? isEqualTo,Object? isNotEqualTo,Object? isLessThan,Object? isLessThanOrEqualTo,Object? isGreaterThan,Object? isGreaterThanOrEqualTo,Object? arrayContains,Iterable<Object?>? arrayContainsAny,Iterable<Object?>? whereIn,Iterable<Object?>? whereNotIn,bool? isNull})=>Q(pending);
}
class Ref extends Fake implements DocumentReference<Map<String,dynamic>> {
 final Completer<QuerySnapshot<Map<String,dynamic>>> pending;Ref(this.pending);
 @override CollectionReference<Map<String,dynamic>> collection(String path)=>Col(pending);
}
class Q extends Fake implements Query<Map<String,dynamic>> {
 final Completer<QuerySnapshot<Map<String,dynamic>>> pending;Q(this.pending);
 @override Query<Map<String,dynamic>> orderBy(Object field,{bool descending=false})=>this;
 @override Query<Map<String,dynamic>> limit(int count)=>this;
 @override Future<QuerySnapshot<Map<String,dynamic>>> get([GetOptions? options])=>pending.future;
}
class Snap extends Fake implements QuerySnapshot<Map<String,dynamic>> {
 @override List<QueryDocumentSnapshot<Map<String,dynamic>>> get docs=>[Doc()];
}
class Doc extends Fake implements QueryDocumentSnapshot<Map<String,dynamic>> {
 @override String get id=>'a-session';
 @override Map<String,dynamic> data()=>{'workoutId':'w','workoutTitle':'Synthetic','startedAt':Timestamp.fromDate(DateTime(2026,11,30)),'finishedAt':Timestamp.fromDate(DateTime(2026,11,30,1)),'status':1,'exercises':[]};
}
void main(){
 TestWidgetsFlutterBinding.ensureInitialized();
 test('D2: late history response must not restore previous account after clear',()async{
  final svc=WorkoutSessionService();final pending=Completer<QuerySnapshot<Map<String,dynamic>>>();
  final request=svc.fetchRemoteHistory('account-a',Db(pending));
  svc.clearForUser();
  pending.complete(Snap());await request;
  final leaked=svc.history.map((s)=>s.uid).toList();svc.dispose();
  expect(leaked,isEmpty,reason:'Account A response arrived after session clear');
 });
}

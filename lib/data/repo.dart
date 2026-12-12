import 'dart:convert';
import 'dart:io';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:file_picker/file_picker.dart';
import '../core/config.dart';
import 'api.dart';
import 'models.dart';

typedef Json = Map<String, dynamic>;

/// All Firestore access (free Spark plan) plus calls to the free Supabase API for
/// push and files. Permissions are enforced by firestore.rules, never by this class.
class Repo {
  Repo(this.uid);
  final String uid;
  FirebaseFirestore get db => FirebaseFirestore.instance;
  DocumentReference<Json> get _user => db.doc('users/$uid');

  // ---------- profile ----------
  Future<void> createProfile({required String name, required String role, required String locale}) async {
    await _user.set({
      'name': name.trim(),
      'role': role,
      'ageConfirmed': true,
      'locale': locale,
      'termsVersion': AppConfig.legalVersion,
      'termsAcceptedAt': FieldValue.serverTimestamp(),
      'createdAt': FieldValue.serverTimestamp(),
    });
    if (role == 'tutor') {
      await db.doc('tutors/$uid').set({'name': name.trim(), 'bio': '', 'subjects': <String>[], 'wilaya': '', 'years': 0});
    }
  }

  Future<void> acceptTerms() => _user.update({'termsVersion': AppConfig.legalVersion, 'termsAcceptedAt': FieldValue.serverTimestamp()});
  Future<void> setLocale(String l) => _user.update({'locale': l});

  Future<void> saveTutor({required String bio, required List<String> subjects, required String wilaya, required int years}) =>
      db.doc('tutors/$uid').update({'bio': bio.trim(), 'subjects': subjects, 'wilaya': wilaya, 'years': years});

  Stream<TutorProfile?> tutor(String id) => db.doc('tutors/$id').snapshots().map((d) => d.exists ? TutorProfile.fromDoc(d) : null);

  // ---------- classes ----------
  Stream<ClassModel?> classStream(String id) => db.doc('classes/$id').snapshots().map((d) => d.exists ? ClassModel.fromDoc(d) : null);

  Stream<List<ClassModel>> classesOf(String tutorId) => db
      .collection('classes')
      .where('tutorId', isEqualTo: tutorId)
      .orderBy('createdAt', descending: true)
      .limit(50)
      .snapshots()
      .map((s) => s.docs.map(ClassModel.fromDoc).toList());

  Stream<String> onlineLink(String classId) => db.doc('classes/$classId/private/info').snapshots().map((d) => (d.data()?['onlineLink'] as String?) ?? '');

  Future<String> createClass(Json data, String link, String tutorName) async {
    final ref = db.collection('classes').doc();
    await ref.set({...data, 'tutorId': uid, 'tutorName': tutorName, 'memberCount': 0, 'status': 'open', 'createdAt': FieldValue.serverTimestamp()});
    await ref.collection('private').doc('info').set({'onlineLink': link});
    return ref.id;
  }

  Future<void> updateClass(String id, Json data, String link) async {
    await db.doc('classes/$id').update(data);
    await db.doc('classes/$id/private/info').set({'onlineLink': link});
  }

  Future<void> setClassOpen(String id, bool open) => db.doc('classes/$id').update({'status': open ? 'open' : 'closed'});

  // ---------- membership ----------
  Stream<MemberModel?> myMembership(String classId) =>
      db.doc('classes/$classId/members/$uid').snapshots().map((d) => d.exists ? MemberModel.fromDoc(d) : null);

  Stream<List<MemberModel>> myMemberships() => db
      .collectionGroup('members')
      .where('uid', isEqualTo: uid)
      .snapshots()
      .map((s) => s.docs.map(MemberModel.fromDoc).toList());

  Future<void> requestJoin(ClassModel c, UserProfile p, String childName) async {
    await db.doc('classes/${c.id}/members/$uid').set({
      'uid': uid,
      'name': p.name,
      'role': p.role,
      'childName': childName,
      'status': 'pending',
      'requestedAt': FieldValue.serverTimestamp(),
      'classId': c.id,
      'classTitle': c.title,
      'tutorId': c.tutorId,
      'tutorName': c.tutorName,
    });
    Api.notify('notify_join', {'classId': c.id});
  }

  Future<void> leave(String classId) => db.doc('classes/$classId/members/$uid').delete();

  Stream<List<MemberModel>> classMembers(String classId) =>
      db.collection('classes/$classId/members').orderBy('requestedAt').snapshots().map((s) => s.docs.map(MemberModel.fromDoc).toList());

  /// Tutor only. Approving also raises the seat counter in the same atomic write.
  Future<void> decide(String classId, String memberUid, bool approve) async {
    final b = db.batch();
    b.update(db.doc('classes/$classId/members/$memberUid'), {'status': approve ? 'approved' : 'rejected', 'decidedAt': FieldValue.serverTimestamp()});
    if (approve) b.update(db.doc('classes/$classId'), {'memberCount': FieldValue.increment(1)});
    await b.commit();
    Api.notify('notify_decision', {'classId': classId, 'memberUid': memberUid});
  }

  Future<void> removeMember(String classId, String memberUid) async {
    final b = db.batch();
    b.delete(db.doc('classes/$classId/members/$memberUid'));
    b.update(db.doc('classes/$classId'), {'memberCount': FieldValue.increment(-1)});
    await b.commit();
  }

  /// Students can leave by themselves, so the tutor's app recounts the real seats.
  Future<void> resyncSeats(String classId) async {
    final n = (await db.collection('classes/$classId/members').where('status', isEqualTo: 'approved').count().get()).count ?? 0;
    final cls = await db.doc('classes/$classId').get();
    if (cls.exists && (cls.data()?['memberCount'] ?? -1) != n) await db.doc('classes/$classId').update({'memberCount': n});
  }

  Future<int> pendingCount(String classId) async =>
      (await db.collection('classes/$classId/members').where('status', isEqualTo: 'pending').count().get()).count ?? 0;

  // ---------- posts ----------
  Stream<QuerySnapshot<Json>> postsSnap(String classId, int limit) =>
      db.collection('classes/$classId/posts').orderBy('createdAt', descending: true).limit(limit).snapshots(includeMetadataChanges: true);

  Stream<PostModel?> post(String classId, String postId) =>
      db.doc('classes/$classId/posts/$postId').snapshots().map((d) => d.exists ? PostModel.fromDoc(d) : null);

  static String? mime(String? ext) => switch ((ext ?? '').toLowerCase()) {
        'pdf' => 'application/pdf',
        'png' => 'image/png',
        'jpg' || 'jpeg' => 'image/jpeg',
        'txt' => 'text/plain',
        'docx' => 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
        'pptx' => 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
        'xlsx' => 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
        _ => null,
      };

  static const allowedExtensions = ['pdf', 'png', 'jpg', 'jpeg', 'txt', 'docx', 'pptx', 'xlsx'];

  Future<void> createPost(String classId, Json data, String authorName, {PlatformFile? file}) async {
    final ref = db.collection('classes/$classId/posts').doc();
    final d = <String, dynamic>{...data, 'authorId': uid, 'authorName': authorName, 'createdAt': FieldValue.serverTimestamp()};
    if (file != null && file.path != null) {
      final type = mime(file.extension);
      if (type == null) throw StateError('file type');
      final path = await Api.upload(classId: classId, postId: ref.id, file: File(file.path!), name: file.name, contentType: type);
      d.addAll({'fileName': file.name, 'filePath': path, 'fileSize': file.size});
    }
    await ref.set(d);
    Api.notify('notify_post', {'classId': classId, 'postId': ref.id});
  }

  Future<void> deletePost(String classId, String postId) async {
    final base = 'classes/$classId/posts/$postId';
    for (final sub in ['comments', 'reactions', 'votes']) {
      await _deleteCollection('$base/$sub');
    }
    await db.doc(base).delete();
    await Api.deleteFiles(classId, postId: postId);
  }

  Future<String> fileUrl(String classId, String path) => Api.downloadUrl(classId, path);

  /// uid -> reaction key. Counts are computed on the phone (no server counters on the free plan).
  Stream<Map<String, String>> reactions(String classId, String postId) => db
      .collection('classes/$classId/posts/$postId/reactions')
      .snapshots()
      .map((s) => {for (final d in s.docs) d.id: (d.data()['emoji'] as String?) ?? ''});

  Future<void> react(String classId, String postId, String? key) {
    final ref = db.doc('classes/$classId/posts/$postId/reactions/$uid');
    return key == null ? ref.delete() : ref.set({'uid': uid, 'emoji': key, 'createdAt': FieldValue.serverTimestamp()});
  }

  /// uid -> chosen option ids.
  Stream<Map<String, List<String>>> votes(String classId, String postId) => db
      .collection('classes/$classId/posts/$postId/votes')
      .snapshots()
      .map((s) => {for (final d in s.docs) d.id: List<String>.from((d.data()['options'] as List?) ?? const [])});

  Future<void> vote(String classId, String postId, List<String> ids) =>
      db.doc('classes/$classId/posts/$postId/votes/$uid').set({'uid': uid, 'options': ids, 'updatedAt': FieldValue.serverTimestamp()});

  Stream<List<CommentModel>> comments(String classId, String postId) => db
      .collection('classes/$classId/posts/$postId/comments')
      .orderBy('createdAt')
      .limit(100)
      .snapshots()
      .map((s) => s.docs.map(CommentModel.fromDoc).toList());

  Future<void> addComment(String classId, String postId, String name, String text) =>
      db.collection('classes/$classId/posts/$postId/comments').add({'authorId': uid, 'authorName': name, 'text': text.trim(), 'createdAt': FieldValue.serverTimestamp()});

  Future<void> deleteComment(String classId, String postId, String id) => db.doc('classes/$classId/posts/$postId/comments/$id').delete();

  // ---------- reviews ----------
  Stream<List<ReviewModel>> reviews(String tutorId) => db
      .collection('tutors/$tutorId/reviews')
      .orderBy('createdAt', descending: true)
      .limit(30)
      .snapshots()
      .map((s) => s.docs.map(ReviewModel.fromDoc).toList());

  Future<({int count, double avg})> reviewStats(String tutorId) async {
    final s = await db.collection('tutors/$tutorId/reviews').aggregate(count(), average('rating')).get();
    return (count: s.count ?? 0, avg: s.getAverage('rating') ?? 0.0);
  }

  Future<ReviewModel?> myReview(String tutorId) async {
    final d = await db.doc('tutors/$tutorId/reviews/$uid').get();
    return d.exists ? ReviewModel.fromDoc(d) : null;
  }

  /// A class of this tutor in which the user is approved, or null.
  Future<String?> eligibleClassFor(String tutorId) async {
    final s = await db.collectionGroup('members').where('uid', isEqualTo: uid).where('tutorId', isEqualTo: tutorId).get();
    for (final d in s.docs) {
      if (d.data()['status'] == 'approved') return d.data()['classId'] as String?;
    }
    return null;
  }

  Future<void> saveReview(String tutorId, String classId, String name, int rating, String text, {required bool exists}) {
    final ref = db.doc('tutors/$tutorId/reviews/$uid');
    if (exists) return ref.update({'rating': rating, 'text': text.trim(), 'updatedAt': FieldValue.serverTimestamp()});
    return ref.set({'authorId': uid, 'authorName': name, 'rating': rating, 'text': text.trim(), 'classId': classId, 'createdAt': FieldValue.serverTimestamp()});
  }

  // ---------- activity (notifications tab) ----------
  Future<List<Activity>> activity({required bool isTutor, required List<MemberModel> memberships}) async {
    final out = <Activity>[];
    if (isTutor) {
      final s = await db.collectionGroup('members').where('tutorId', isEqualTo: uid).where('status', isEqualTo: 'pending').get();
      for (final d in s.docs) {
        final m = MemberModel.fromDoc(d);
        if (m.requestedAt != null) out.add(Activity(kind: 'join_request', classId: m.classId, classTitle: m.classTitle, name: m.name, postTitle: '', at: m.requestedAt!));
      }
    } else {
      for (final m in memberships) {
        if ((m.status == 'approved' || m.status == 'rejected') && m.decidedAt != null) {
          out.add(Activity(kind: m.status == 'approved' ? 'join_approved' : 'join_rejected', classId: m.classId, classTitle: m.classTitle, name: m.name, postTitle: '', at: m.decidedAt!));
        }
      }
      final approved = memberships.where((m) => m.status == 'approved').take(10);
      final lists = await Future.wait(approved.map((m) async {
        final s = await db.collection('classes/${m.classId}/posts').orderBy('createdAt', descending: true).limit(3).get();
        return [
          for (final d in s.docs)
            if (d.data()['createdAt'] is Timestamp)
              Activity(kind: 'new_post', classId: m.classId, classTitle: m.classTitle, name: '', postTitle: (d.data()['title'] as String?) ?? '', at: (d.data()['createdAt'] as Timestamp).toDate()),
        ];
      }));
      for (final l in lists) {
        out.addAll(l);
      }
    }
    out.sort((a, b) => b.at.compareTo(a.at));
    return out.take(60).toList();
  }

  // ---------- children, blocks, reports ----------
  Stream<List<ChildModel>> children() => db.collection('users/$uid/children').snapshots().map((s) => s.docs.map(ChildModel.fromDoc).toList());
  Future<void> addChild(String name, String level) => db.collection('users/$uid/children').add({'name': name.trim(), 'level': level});
  Future<void> removeChild(String id) => db.doc('users/$uid/children/$id').delete();

  Stream<Map<String, String>> blocks() =>
      db.collection('users/$uid/blocks').snapshots().map((s) => {for (final d in s.docs) d.id: (d.data()['name'] as String?) ?? ''});
  Future<void> block(String otherUid, String name) => db.doc('users/$uid/blocks/$otherUid').set({'name': name, 'createdAt': FieldValue.serverTimestamp()});
  Future<void> unblock(String otherUid) => db.doc('users/$uid/blocks/$otherUid').delete();

  Future<void> report(String targetPath, String targetUid, String reason) =>
      db.collection('reports').add({'reporterId': uid, 'targetPath': targetPath, 'targetUid': targetUid, 'reason': reason.trim(), 'createdAt': FieldValue.serverTimestamp()});

  // ---------- data rights (done on the phone: no server on the free plan) ----------
  Object? _clean(Object? v) {
    if (v is Timestamp) return v.toDate().toIso8601String();
    if (v is Map) return {for (final e in v.entries) '${e.key}': _clean(e.value)};
    if (v is List) return v.map(_clean).toList();
    return v;
  }

  Future<List<Json>> _list(Query<Json> q) async => (await q.get()).docs.map((d) => <String, dynamic>{'id': d.id, ...d.data()}).toList();

  Future<String> exportData() async {
    final data = {
      'exportedAt': DateTime.now().toUtc().toIso8601String(),
      'profile': (await _user.get()).data(),
      'tutorProfile': (await db.doc('tutors/$uid').get()).data(),
      'children': await _list(db.collection('users/$uid/children')),
      'blockedUsers': await _list(db.collection('users/$uid/blocks')),
      'memberships': await _list(db.collectionGroup('members').where('uid', isEqualTo: uid)),
      'comments': await _list(db.collectionGroup('comments').where('authorId', isEqualTo: uid)),
      'reviews': await _list(db.collectionGroup('reviews').where('authorId', isEqualTo: uid)),
      'classesCreated': await _list(db.collection('classes').where('tutorId', isEqualTo: uid)),
    };
    return const JsonEncoder.withIndent('  ').convert(_clean(data));
  }

  Future<void> _deleteCollection(String path) async {
    while (true) {
      final s = await db.collection(path).limit(200).get();
      if (s.docs.isEmpty) return;
      final b = db.batch();
      for (final d in s.docs) {
        b.delete(d.reference);
      }
      await b.commit();
    }
  }

  Future<void> _deleteAll(Query<Json> q) async {
    final s = await q.get();
    for (final d in s.docs) {
      await d.reference.delete();
    }
  }

  /// Deletes everything this user owns. The caller deletes the login afterwards.
  Future<void> deleteAllData({required bool tutor}) async {
    await _deleteAll(db.collectionGroup('members').where('uid', isEqualTo: uid));
    await _deleteAll(db.collectionGroup('comments').where('authorId', isEqualTo: uid));
    await _deleteAll(db.collectionGroup('reviews').where('authorId', isEqualTo: uid));
    await _deleteAll(db.collectionGroup('reactions').where('uid', isEqualTo: uid));
    await _deleteAll(db.collectionGroup('votes').where('uid', isEqualTo: uid));
    if (tutor) {
      final classes = await db.collection('classes').where('tutorId', isEqualTo: uid).get();
      for (final c in classes.docs) {
        await Api.deleteFiles(c.id);
        final base = 'classes/${c.id}';
        final posts = await db.collection('$base/posts').get();
        for (final p in posts.docs) {
          for (final sub in ['comments', 'reactions', 'votes']) {
            await _deleteCollection('$base/posts/${p.id}/$sub');
          }
          await p.reference.delete();
        }
        await _deleteCollection('$base/members');
        await _deleteCollection('$base/private');
        await c.reference.delete();
      }
      await _deleteCollection('tutors/$uid/reviews');
      await db.doc('tutors/$uid').delete();
    }
    for (final sub in ['children', 'blocks', 'tokens']) {
      await _deleteCollection('users/$uid/$sub');
    }
    await _user.delete();
  }
}

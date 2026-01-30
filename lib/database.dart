import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

class DatabaseService {
  final String uid;
  DatabaseService(this.uid);

  final CollectionReference _users = FirebaseFirestore.instance.collection('users');

  // --- User Profile (Goal, Weight, Units) ---

  Future<void> updateUserProfile({
    required String gender,
    required double weight,
    required double height,
    required String unitWeight,
    required String unitVolume,
    required int dailyGoal,
  }) async {
    return await _users.doc(uid).set({
      'gender': gender,
      'weight': weight,
      'height': height,
      'unit_weight': unitWeight,
      'unit_volume': unitVolume,
      'daily_goal': dailyGoal,
      'last_updated': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  }

  Future<Map<String, dynamic>?> getUserProfile() async {
    try {
      final doc = await _users.doc(uid).get();
      if (doc.exists) {
        return doc.data() as Map<String, dynamic>;
      }
      return null;
    } catch (e) {
      print('Error getting profile: $e');
      return null;
    }
  }

  // --- Water History ---

  // Collection reference for history
  CollectionReference get _history => _users.doc(uid).collection('history');

  Future<void> addWaterEntry(int amount, String type, DateTime time) async {
    await _history.add({
      'amount': amount,
      'type': type,
      'timestamp': Timestamp.fromDate(time),
    });
  }

  Future<void> deleteWaterEntry(String docId) async {
    await _history.doc(docId).delete();
  }

  Stream<List<Map<String, dynamic>>> get historyStream {
    return _history
        .orderBy('timestamp', descending: true)
        .snapshots()
        .map((snapshot) {
      return snapshot.docs.map((doc) {
        final data = doc.data() as Map<String, dynamic>;
        data['id'] = doc.id; // Include Doc ID for deletion
        return data;
      }).toList();
    });
  }

  // Helper to load today's total for the main screen
  Future<int> getTodayTotal() async {
    final now = DateTime.now();
    final startOfDay = DateTime(now.year, now.month, now.day);
    final endOfDay = startOfDay.add(const Duration(days: 1));

    try {
      final snapshot = await _history
          .where('timestamp', isGreaterThanOrEqualTo: Timestamp.fromDate(startOfDay))
          .where('timestamp', isLessThan: Timestamp.fromDate(endOfDay))
          .get();

      int total = 0;
      for (var doc in snapshot.docs) {
        final data = doc.data() as Map<String, dynamic>;
        total += (data['amount'] as num).toInt();
      }
      return total;
    } catch (e) {
      print('Error calculating today total: $e');
      return 0;
    }
  }
}

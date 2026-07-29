import 'package:firebase_core/firebase_core.dart';

/// Firebase config for the web app ("ExamSaver Web" in the Firebase console).
/// Native platforms use google-services.json / GoogleService-Info.plist instead.
const FirebaseOptions kFirebaseWebOptions = FirebaseOptions(
  apiKey: 'AIzaSyDEK9CBDEMx-7HiBtwTvVspcJ7G5UVpsqY',
  appId: '1:514755099532:web:b32d67fc1fe8f71281b4a9',
  messagingSenderId: '514755099532',
  projectId: 'examsaverapp',
  authDomain: 'examsaverapp.firebaseapp.com',
  storageBucket: 'examsaverapp.firebasestorage.app',
);

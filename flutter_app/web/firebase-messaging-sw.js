/* Firebase Cloud Messaging service worker.
   Displays push notifications while the ExamSaver tab is backgrounded/closed.
   Registered automatically by firebase_messaging when the app requests a token. */

importScripts('https://www.gstatic.com/firebasejs/10.13.2/firebase-app-compat.js');
importScripts('https://www.gstatic.com/firebasejs/10.13.2/firebase-messaging-compat.js');

firebase.initializeApp({
  apiKey: 'AIzaSyDEK9CBDEMx-7HiBtwTvVspcJ7G5UVpsqY',
  appId: '1:514755099532:web:b32d67fc1fe8f71281b4a9',
  messagingSenderId: '514755099532',
  projectId: 'examsaverapp',
  authDomain: 'examsaverapp.firebaseapp.com',
  storageBucket: 'examsaverapp.firebasestorage.app',
});

// Instantiating messaging is enough: notification payloads are displayed
// automatically, and webpush.fcm_options.link handles the click-through.
firebase.messaging();

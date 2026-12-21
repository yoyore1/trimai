/// Stand-ins. The real bundle ID is put in when this is sent to the server, and the AI key is a secret there. Neither belongs in Git.
export const bundleID = "com.example.trimai";
/// Apple Root CA - G3, the SHA-256 mark macOS shows for it. Only Apple can sign with it.
export const appleRoot = "63343abfb89a6a03ebb57e9b3f5fa7be7c4f5c756f3017b3a8c488c3653e9179";
/// Requests a day, for one plan and for everyone together. Past these the app's own rules do the work.
export const mostEach = 120;
export const mostTogether = 1500;
/// About two hours of talking.
export const longestQuestion = 100_000;

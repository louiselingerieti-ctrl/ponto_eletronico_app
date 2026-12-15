import 'package:http/http.dart' as http;

/// Um cliente só para todas as portas do servidor: a conexão segura aberta no
/// login serve às demais telas (cada cliente novo abriria a sua).
http.Client backendHttpClient() => http.Client();

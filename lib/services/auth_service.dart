import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'push_notification_service.dart';

class FarmaciaSession {
  final String id;
  final String nombre;
  final String mqttUser;
  final String mqttPassword;
  final double tempMin;
  final double tempMax;
  final List<Map<String, dynamic>> heladeras;

  FarmaciaSession({
    required this.id,
    required this.nombre,
    required this.mqttUser,
    required this.mqttPassword,
    required this.tempMin,
    required this.tempMax,
    required this.heladeras,
  });

  factory FarmaciaSession.fromJson(Map<String, dynamic> j) {
    return FarmaciaSession(
      id: j['id'],
      nombre: j['nombre'],
      mqttUser: j['mqtt_user'],
      mqttPassword: j['mqtt_password'],
      // temp_min/temp_max a nivel farmacia quedan como fallback legacy;
      // el rango real que se usa ahora es el de cada heladera individual.
      tempMin: (j['temp_min'] as num).toDouble(),
      tempMax: (j['temp_max'] as num).toDouble(),
      heladeras: (j['heladeras'] as List)
          .map((h) => {
                'id': h['id'].toString(),
                'nombre': h['nombre'].toString(),
                'temp_min': (h['temp_min'] as num?)?.toDouble() ?? 2.0,
                'temp_max': (h['temp_max'] as num?)?.toDouble() ?? 8.0,
              })
          .toList(),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'nombre': nombre,
        'mqtt_user': mqttUser,
        'mqtt_password': mqttPassword,
        'temp_min': tempMin,
        'temp_max': tempMax,
        'heladeras': heladeras,
      };
}

class AuthService {
  static const String _baseUrl = 'https://vigilanciatermica.duckdns.org';
  static const String _keyToken = 'auth_token';
  static const String _keySession = 'auth_session';

  Future<FarmaciaSession> login(String email, String password) async {
    final res = await http
        .post(
          Uri.parse('$_baseUrl/login'),
          headers: {'Content-Type': 'application/json'},
          body: json.encode({'email': email, 'password': password}),
        )
        .timeout(const Duration(seconds: 15));

    final data = json.decode(res.body) as Map<String, dynamic>;

    if (res.statusCode != 200 || data['ok'] != true) {
      throw Exception(data['mensaje'] ?? 'Error de autenticación');
    }

    final session = FarmaciaSession.fromJson(data['farmacia']);
    final token = data['token'] as String;

    await _guardarSesion(token, session);
    return session;
  }

  Future<void> _guardarSesion(String token, FarmaciaSession session) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyToken, token);
    await prefs.setString(_keySession, json.encode(session.toJson()));
  }

  Future<FarmaciaSession?> sesionGuardada() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_keySession);
    if (raw == null) return null;
    try {
      return FarmaciaSession.fromJson(json.decode(raw));
    } catch (_) {
      return null;
    }
  }

  Future<String?> token() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_keyToken);
  }

  /// Encabezados con el token de sesion para las consultas de datos
  /// (/ultimo, /ultimos, /historial, /estadisticas), que exigen login.
  Future<Map<String, String>> headersAutorizados() async {
    final t = await token();
    return {if (t != null) 'Authorization': 'Bearer $t'};
  }

  Future<void> logout() async {
    // 1) Avisar al servidor que este celular ya no debe recibir las alertas de
    //    esta cuenta (sin esto las sigue recibiendo aunque entre otro usuario).
    try {
      final fcm = PushNotificationService().token;
      final t = await token();
      if (fcm != null && t != null) {
        await http.delete(
          Uri.parse('$_baseUrl/api/mi/fcm_token'),
          headers: {
            'Content-Type': 'application/json',
            'Authorization': 'Bearer $t',
          },
          body: json.encode({'token': fcm}),
        ).timeout(const Duration(seconds: 6));
      }
    } catch (e) {
      // Sin red: el servidor igual lo corrige cuando este celular entre con otra cuenta.
    }
    // 2) Soltar el token de Firebase: el proximo login recibe uno nuevo.
    await PushNotificationService().soltarToken();
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_keyToken);
    await prefs.remove(_keySession);
  }

  /// Actualiza el rango de temperatura (min/max) de una heladera puntual.
  /// Lanza una excepción con el mensaje del servidor si falla.
  Future<void> actualizarRangoHeladera({
    required String heladeraId,
    required double tempMin,
    required double tempMax,
  }) async {
    final token = await this.token();
    if (token == null) throw Exception('Sesión no encontrada, volvé a loguearte');

    final res = await http.put(
      Uri.parse('$_baseUrl/api/mi/heladera/$heladeraId/rango'),
      headers: {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $token',
      },
      body: json.encode({'temp_min': tempMin, 'temp_max': tempMax}),
    ).timeout(const Duration(seconds: 15));

    final data = json.decode(res.body) as Map<String, dynamic>;
    if (res.statusCode != 200 || data['ok'] != true) {
      throw Exception(data['mensaje'] ?? 'No se pudo actualizar el rango');
    }
  }

  /// Pide al servidor que envíe un email de "olvidé mi contraseña".
  /// El servidor siempre responde con éxito (exista o no ese email),
  /// así que esto rara vez lanza excepción salvo error de red.
  Future<String> solicitarResetPassword(String email) async {
    final res = await http.post(
      Uri.parse('$_baseUrl/solicitar_reset'),
      headers: {'Content-Type': 'application/json'},
      body: json.encode({'email': email}),
    ).timeout(const Duration(seconds: 15));

    final data = json.decode(res.body) as Map<String, dynamic>;
    return data['mensaje'] ??
        'Si el email existe, te enviamos instrucciones para restablecer tu contraseña.';
  }

  /// Cambia la contraseña de la farmacia logueada. Lanza una excepción con
  /// el mensaje del servidor si la contraseña actual es incorrecta o si
  /// la nueva no cumple los requisitos mínimos.
  Future<void> cambiarPassword({
    required String passwordActual,
    required String passwordNueva,
  }) async {
    final token = await this.token();
    if (token == null) throw Exception('Sesión no encontrada, volvé a loguearte');

    final res = await http.put(
      Uri.parse('$_baseUrl/api/mi/password'),
      headers: {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $token',
      },
      body: json.encode({
        'password_actual': passwordActual,
        'password_nueva': passwordNueva,
      }),
    ).timeout(const Duration(seconds: 15));

    final data = json.decode(res.body) as Map<String, dynamic>;
    if (res.statusCode != 200 || data['ok'] != true) {
      throw Exception(data['mensaje'] ?? 'No se pudo cambiar la contraseña');
    }
  }

  /// Manda el token FCM (notificaciones push) al servidor, asociado a la
  /// farmacia logueada. Se llama despues del login y cuando el token
  /// cambia (FCM a veces lo renueva).
  Future<void> enviarFcmToken(String fcmToken) async {
    final token = await this.token();
    if (token == null) return;
    try {
      await http.post(
        Uri.parse('$_baseUrl/api/mi/fcm_token'),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $token',
        },
        body: json.encode({'token': fcmToken}),
      ).timeout(const Duration(seconds: 10));
    } catch (e) {
      // Silencioso: si falla, no es critico, se reintenta en el proximo login.
    }
  }
}

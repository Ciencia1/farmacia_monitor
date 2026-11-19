import 'package:flutter/material.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:intl/intl.dart';
import '../models/temp_reading.dart';
import '../theme/app_theme.dart';

// ── Badge de conexión al broker ───────────────────────
class ConnectionBadge extends StatelessWidget {
  final String label;
  final bool connected;

  const ConnectionBadge({super.key, required this.label, required this.connected});

  @override
  Widget build(BuildContext context) {
    final color = connected ? AppTheme.tempOk : AppTheme.tempDanger;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withOpacity(0.12),
        borderRadius: BorderRadius.circular(99),
        border: Border.all(color: color.withOpacity(0.4), width: 0.5),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(width: 6, height: 6,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
          const SizedBox(width: 6),
          Text(label,
              style: TextStyle(color: color, fontSize: 11,
                  fontWeight: FontWeight.w500, letterSpacing: 0.05)),
        ],
      ),
    );
  }
}

// ── Mini stat card ────────────────────────────────────
class StatCard extends StatelessWidget {
  final String label;
  final String value;
  final Color? valueColor;
  final IconData? icon;

  const StatCard({super.key, required this.label, required this.value,
      this.valueColor, this.icon});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      decoration: BoxDecoration(
        color: AppTheme.bgCard,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.border, width: 0.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (icon != null) ...[
                Icon(icon, color: AppTheme.textMuted, size: 12),
                const SizedBox(width: 3),
              ],
              Flexible(
                child: Text(label.toUpperCase(),
                    style: const TextStyle(color: AppTheme.textMuted,
                        fontSize: 9, letterSpacing: 0.06),
                    overflow: TextOverflow.ellipsis),
              ),
            ],
          ),
          const SizedBox(height: 5),
          Text(value,
              style: TextStyle(
                  color: valueColor ?? AppTheme.textPrimary,
                  fontSize: 18, fontWeight: FontWeight.w500)),
        ],
      ),
    );
  }
}

// ── Gráfico de historial ─────────────────────────────
// Cuando el sensor está offline, la línea se interrumpe
class TempHistoryChart extends StatelessWidget {
  final List<TempReading> readings;
  final bool sensorOnline;
  final double tempMin;
  final double tempMax;

  const TempHistoryChart({
    super.key,
    required this.readings,
    this.sensorOnline = true,
    this.tempMin = 2.0,
    this.tempMax = 8.0,
  });

  @override
  Widget build(BuildContext context) {
    if (readings.isEmpty) {
      return const Center(
        child: Text('Sin datos de historial',
            style: TextStyle(color: AppTheme.textMuted)),
      );
    }

    // Muestreamos por franjas de tiempo iguales a lo largo de TODO el
    // rango de 'readings' (no solo los ultimos puntos), y de cada franja
    // priorizamos el valor mas extremo (el que mas se aleja del rango
    // normal), no uno al azar. Asi cualquier pico o valle real queda
    // garantizado en el grafico, coincidiendo siempre con lo que dice
    // el registro de eventos (que usa los datos crudos completos).
    List<TempReading> pts;
    const maxPuntos = 120;
    if (readings.length <= maxPuntos) {
      pts = readings;
    } else {
      final inicio = readings.first.timestamp;
      final fin = readings.last.timestamp;
      final duracionTotal = fin.difference(inicio).inMilliseconds;
      final duracionFranja = duracionTotal / maxPuntos;

      double severidad(TempReading r) {
        if (r.temperatura > tempMax) {
          return r.temperatura - tempMax;
        }
        if (r.temperatura < tempMin) {
          return tempMin - r.temperatura;
        }
        return 0;
      }

      final seleccionados = <TempReading>[];
      int idx = 0;
      for (int franja = 0; franja < maxPuntos; franja++) {
        final desde = inicio.add(
            Duration(milliseconds: (franja * duracionFranja).round()));
        final hasta = inicio.add(
            Duration(milliseconds: ((franja + 1) * duracionFranja).round()));

        TempReading? mejor;
        while (idx < readings.length &&
            (readings[idx].timestamp.isBefore(hasta) || franja == maxPuntos - 1)) {
          final r = readings[idx];
          if (r.timestamp.isBefore(desde)) { idx++; continue; }
          if (mejor == null || severidad(r) > severidad(mejor)) mejor = r;
          idx++;
        }
        if (mejor != null) seleccionados.add(mejor);
      }
      pts = seleccionados.isEmpty ? readings : seleccionados;
    }

    final spots = pts.asMap().entries
        .map((e) => FlSpot(e.key.toDouble(), e.value.temperatura))
        .toList();

    // Antes esto tenía límites fijos (-6°C a 16°C, clamp) pensados para el
    // rango viejo de 2-8°C. Como ahora el rango varía por heladera y puede
    // haber heladeras bajo cero o con máximos más altos, el eje se adapta
    // dinámicamente: toma el mínimo/máximo entre los datos reales Y el
    // rango configurado, así ninguna lectura queda cortada y las líneas
    // de referencia (tempMin/tempMax) siempre se ven en pantalla.
    final datosMin =
        pts.map((r) => r.temperatura).reduce((a, b) => a < b ? a : b);
    final datosMax =
        pts.map((r) => r.temperatura).reduce((a, b) => a > b ? a : b);
    final minY = (datosMin < tempMin ? datosMin : tempMin) - 1;
    final maxY = (datosMax > tempMax ? datosMax : tempMax) + 1;

    // Color de la línea: gris si offline, verde si online
    final lineColor = sensorOnline ? AppTheme.tempOk : AppTheme.textMuted;

    return Stack(
      children: [
        LineChart(
          LineChartData(
            minY: minY, maxY: maxY,
            clipData: const FlClipData.all(),
            gridData: FlGridData(
              show: true, drawVerticalLine: false, horizontalInterval: 2,
              getDrawingHorizontalLine: (_) =>
                  const FlLine(color: AppTheme.border, strokeWidth: 0.5),
            ),
            borderData: FlBorderData(show: false),
            titlesData: FlTitlesData(
              leftTitles: AxisTitles(
                sideTitles: SideTitles(
                  showTitles: true, reservedSize: 30, interval: 2,
                  getTitlesWidget: (val, _) => Text('${val.toInt()}°',
                      style: const TextStyle(
                          color: AppTheme.textMuted, fontSize: 10)),
                ),
              ),
              bottomTitles: AxisTitles(
                sideTitles: SideTitles(
                  showTitles: true, reservedSize: 20,
                  interval: (pts.length / 4).ceilToDouble(),
                  getTitlesWidget: (val, _) {
                    final idx = val.toInt();
                    if (idx < 0 || idx >= pts.length) return const SizedBox();
                    return Text(DateFormat('HH:mm').format(pts[idx].timestamp),
                        style: const TextStyle(
                            color: AppTheme.textMuted, fontSize: 9));
                  },
                ),
              ),
              rightTitles: const AxisTitles(
                  sideTitles: SideTitles(showTitles: false)),
              topTitles: const AxisTitles(
                  sideTitles: SideTitles(showTitles: false)),
            ),
            extraLinesData: ExtraLinesData(horizontalLines: [
              HorizontalLine(
                y: tempMax,
                color: AppTheme.tempDanger.withOpacity(0.5),
                strokeWidth: 1, dashArray: [6, 4],
                label: HorizontalLineLabel(
                  show: true, alignment: Alignment.topRight,
                  labelResolver: (_) => '${tempMax.toStringAsFixed(0)}°C',
                  style: const TextStyle(color: AppTheme.tempDanger, fontSize: 10),
                ),
              ),
              HorizontalLine(
                y: tempMin,
                color: AppTheme.tempCold.withOpacity(0.5),
                strokeWidth: 1, dashArray: [6, 4],
                label: HorizontalLineLabel(
                  show: true, alignment: Alignment.bottomRight,
                  labelResolver: (_) => '${tempMin.toStringAsFixed(0)}°C',
                  style: const TextStyle(color: AppTheme.tempCold, fontSize: 10),
                ),
              ),
            ]),
            lineBarsData: [
              LineChartBarData(
                spots: spots,
                isCurved: true, curveSmoothness: 0.3,
                color: lineColor,
                barWidth: 2, isStrokeCapRound: true,
                dotData: FlDotData(
                  show: true,
                  getDotPainter: (spot, _, __, ___) {
                    final temp = spot.y;
                    final c = sensorOnline
                        ? AppTheme.tempColor(temp, tempMin, tempMax)
                        : AppTheme.textMuted;
                    final showDot = sensorOnline &&
                        (temp < tempMin || temp > (tempMax - 0.5));
                    return FlDotCirclePainter(
                      radius: showDot ? 4 : 0,
                      color: c,
                      strokeWidth: showDot ? 2 : 0,
                      strokeColor: Colors.white,
                    );
                  },
                ),
                belowBarData: BarAreaData(
                  show: true,
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      lineColor.withOpacity(0.18),
                      lineColor.withOpacity(0.0),
                    ],
                  ),
                ),
              ),
            ],
            lineTouchData: LineTouchData(
              touchTooltipData: LineTouchTooltipData(
                getTooltipColor: (_) => AppTheme.bgCard,
                tooltipBorder: const BorderSide(color: AppTheme.border),
                getTooltipItems: (spots) => spots.map((s) {
                  final idx = s.spotIndex;
                  final reading = idx < pts.length ? pts[idx] : null;
                  final time = reading != null
                      ? DateFormat('HH:mm').format(reading.timestamp)
                      : '';
                  return LineTooltipItem(
                    '${s.y.toStringAsFixed(1)}°C\n',
                    TextStyle(
                        color: sensorOnline
                            ? AppTheme.tempColor(s.y, tempMin, tempMax)
                            : AppTheme.textMuted,
                        fontWeight: FontWeight.w600, fontSize: 13),
                    children: [
                      TextSpan(text: time,
                          style: const TextStyle(color: AppTheme.textMuted,
                              fontSize: 10, fontWeight: FontWeight.normal)),
                    ],
                  );
                }).toList(),
              ),
            ),
          ),
        ),
        // Banner de "sin señal" sobre el gráfico cuando está offline
        if (!sensorOnline)
          Positioned(
            top: 0, left: 0, right: 0,
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 4),
              color: AppTheme.tempDanger.withOpacity(0.15),
              child: const Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.wifi_off_rounded,
                      color: AppTheme.tempDanger, size: 12),
                  SizedBox(width: 4),
                  Text('Sensor sin señal — último dato conocido',
                      style: TextStyle(
                          color: AppTheme.tempDanger,
                          fontSize: 10,
                          fontWeight: FontWeight.w500)),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

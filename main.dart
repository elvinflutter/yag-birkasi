import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

final notes = FlutterLocalNotificationsPlugin();
const viscosities = ['0W-8', '0W-16', '0W-20', '0W-30', '0W-40', '5W-20', '5W-30', '5W-40',
  '5W-50', '10W-30', '10W-40', '10W-50', '10W-60', '15W-40', '15W-50', '20W-40', '20W-50'];

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  tzdata.initializeTimeZones();
  tz.setLocalLocation(tz.getLocation('Asia/Baku'));
  await notes.initialize(
      settings: const InitializationSettings(
          android: AndroidInitializationSettings('@mipmap/ic_launcher')));
  runApp(const MaterialApp(
      title: 'Yağ birkası', debugShowCheckedModeBanner: false, home: Home()));
}

DateTime day(String s) => DateTime.parse(s);
String iso(DateTime d) => d.toIso8601String().substring(0, 10);
String fmt(String s) => s.split('-').reverse().join('.');
DateTime addMonths(DateTime d, int m) {
  final last = DateTime(d.year, d.month + m + 1, 0).day;
  return DateTime(d.year, d.month + m, d.day > last ? last : d.day);
}

/// Hər maşın üçün ən son yağ dəyişmə.
List<Map<String, dynamic>> latest(List<Map<String, dynamic>> all) {
  final map = <String, Map<String, dynamic>>{};
  for (final r in all) {
    final old = map[r['plate']];
    if (old == null || (r['date'] as String).compareTo(old['date']) > 0) {
      map[r['plate']] = r;
    }
  }
  return map.values.toList();
}

/// Bütün bildirişləri silib yenidən planlayır.
Future<void> schedule(List<Map<String, dynamic>> all) async {
  await notes.cancelAll();
  var id = 0;
  Future<void> at(DateTime d, String title, String body) async {
    final when = tz.TZDateTime(tz.local, d.year, d.month, d.day, 10);
    if (!when.isAfter(tz.TZDateTime.now(tz.local))) return;
    await notes.zonedSchedule(
        id: id++,
        title: title,
        body: body,
        scheduledDate: when,
        notificationDetails: const NotificationDetails(
            android: AndroidNotificationDetails('oil', 'Yağ xəbərdarlıqları',
                importance: Importance.high, priority: Priority.high)),
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle);
  }

  for (final r in latest(all)) {
    final plate = r['plate'] as String;
    final next = day(r['nextDate']);
    for (final n in [10, 5]) {
      await at(DateTime(next.year, next.month, next.day - n), plate,
          'Yağ dəyişməyə $n gün qaldı');
    }
    final upd = day(r['upd']);
    for (var k = 1; k <= 12; k++) {
      await at(DateTime(upd.year, upd.month, upd.day + 30 * k), plate,
          'Maşının cari probeqini yazın');
    }
    if (r['lowSince'] != null) {
      final low = day(r['lowSince']);
      for (var k = 0; k < 24; k++) {
        await at(DateTime(low.year, low.month, low.day + 1 + 5 * k), plate,
            'Yağ dəyişmə limitinə az qalıb');
      }
    }
  }
}

class Home extends StatefulWidget {
  const Home({super.key});
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  final form = GlobalKey<FormState>();
  final plate = TextEditingController(), car = TextEditingController();
  final km = TextEditingController(), brand = TextEditingController();
  final ikm = TextEditingController(text: '8000');
  final imo = TextEditingController(text: '6');
  DateTime date = DateTime.now();
  String visc = '5W-30';
  final filters = <String>{'Yağ'};
  List<Map<String, dynamic>> records = [];

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    final list = (jsonDecode(p.getString('records') ?? '[]') as List)
        .cast<Map<String, dynamic>>();
    if (!mounted) return;
    setState(() => records = list);
    await notes
        .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
        ?.requestNotificationsPermission();
    await schedule(records);
  }

  Future<void> persist() async {
    setState(() {});
    final p = await SharedPreferences.getInstance();
    await p.setString('records', jsonEncode(records));
    await schedule(records);
  }

  void say(String s) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));

  void checkLow(Map<String, dynamic> r) {
    if (r['next'] - r['cur'] <= 1000) {
      r['lowSince'] ??= iso(DateTime.now());
    } else {
      r['lowSince'] = null;
    }
  }

  Future<void> save() async {
    if (!form.currentState!.validate()) return;
    final k = int.parse(km.text);
    final r = <String, dynamic>{
      'plate': plate.text.trim().toUpperCase(),
      'car': car.text.trim(),
      'date': iso(date),
      'km': k,
      'cur': k,
      'upd': iso(date),
      'next': k + int.parse(ikm.text),
      'nextDate': iso(addMonths(date, int.parse(imo.text))),
      'oil': '${brand.text.trim()} $visc'.trim(),
      'filters': filters.join(', '),
    };
    checkLow(r);
    records.insert(0, r);
    await persist();
    if (mounted) say('Yadda saxlanıldı');
  }

  Future<void> updateKm(Map<String, dynamic> r) async {
    final c = TextEditingController();
    final v = await showDialog<int>(
        context: context,
        builder: (ctx) => AlertDialog(
              title: Text('Cari probeq: ${r['plate']}'),
              content: TextField(
                  controller: c,
                  autofocus: true,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: InputDecoration(hintText: '${r['cur']} km')),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(ctx, int.tryParse(c.text)),
                    child: const Text('Yenilə'))
              ],
            ));
    if (v == null || !mounted) return;
    if (v < r['cur']) return say('${r['cur']} km-dən az ola bilməz');
    r['cur'] = v;
    r['upd'] = iso(DateTime.now());
    checkLow(r);
    await persist();
  }

  Widget field(TextEditingController c, String label,
          {bool number = false, bool required = true}) =>
      TextFormField(
        controller: c,
        decoration: InputDecoration(labelText: label),
        keyboardType: number ? TextInputType.number : TextInputType.text,
        inputFormatters: number ? [FilteringTextInputFormatter.digitsOnly] : null,
        validator: (v) =>
            required && (v == null || v.trim().isEmpty) ? 'Doldurun' : null,
      );

  Widget card(Map<String, dynamic> r) {
    final left = r['next'] - r['cur'];
    final days = day(r['nextDate']).difference(day(iso(DateTime.now()))).inDays;
    final current = latest(records).contains(r);
    return Card(
      color: current && (left <= 1000 || days <= 10) ? Colors.amber.shade200 : null,
      child: ListTile(
        title: Text('${r['plate']} ${r['car']}'),
        subtitle: Text('Dəyişildi: ${fmt(r['date'])}, ${r['km']} km\n'
            'Növbəti: ${r['next']} km və ya ${fmt(r['nextDate'])}\n'
            '${current ? 'Qalıb: $left km, $days gün\n' : ''}'
            'Yağ: ${r['oil']}\nFiltrlər: ${r['filters']}'),
        onTap: current ? () => updateKm(r) : null,
        trailing: IconButton(
            icon: const Icon(Icons.delete_outline),
            tooltip: 'Sil',
            onPressed: () async {
              final ok = await showDialog<bool>(
                  context: context,
                  builder: (ctx) => AlertDialog(title: const Text('Qeyd silinsin?'), actions: [
                        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Xeyr')),
                        TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Sil')),
                      ]));
              if (ok != true) return;
              records.remove(r);
              await persist();
            }),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Yağ birkası')),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Form(
              key: form,
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                field(plate, 'Dövlət nömrəsi'),
                field(car, 'Maşın', required: false),
                TextButton.icon(
                  icon: const Icon(Icons.calendar_today),
                  label: Text('Dəyişmə tarixi: ${fmt(iso(date))}'),
                  onPressed: () async {
                    final d = await showDatePicker(
                        context: context,
                        initialDate: date,
                        firstDate: DateTime(2020),
                        lastDate: DateTime.now());
                    if (d != null) setState(() => date = d);
                  },
                ),
                field(km, 'Probeq (km)', number: true),
                field(ikm, 'Interval (km)', number: true),
                field(imo, 'Interval (ay)', number: true),
                DropdownButtonFormField<String>(
                  initialValue: visc,
                  decoration: const InputDecoration(labelText: 'Yağın özlülüyü'),
                  items: [for (final v in viscosities) DropdownMenuItem(value: v, child: Text(v))],
                  onChanged: (v) => visc = v!,
                ),
                field(brand, 'Yağın markası', required: false),
                Wrap(spacing: 8, children: [
                  for (final f in ['Yağ', 'Hava', 'Salon', 'Yanacaq'])
                    FilterChip(
                        label: Text(f),
                        selected: filters.contains(f),
                        onSelected: (on) => setState(() => on ? filters.add(f) : filters.remove(f))),
                ]),
                FilledButton(onPressed: save, child: const Text('Yadda saxla')),
              ]),
            ),
            const SizedBox(height: 16),
            const Text('Probeqi yeniləmək üçün qeydə toxunun.'),
            for (final r in records) card(r),
          ]),
        ),
      );
}

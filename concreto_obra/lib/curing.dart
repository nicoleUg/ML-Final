import 'package:flutter/material.dart';

import 'strength.dart';

class CuringPage extends StatefulWidget {
  const CuringPage({super.key, this.request = requestService, this.weather});

  final ServiceRequest request;
  final Widget? weather;

  @override
  State<CuringPage> createState() => _CuringPageState();
}

class _CuringPageState extends State<CuringPage> {
  final age = TextEditingController();
  Map<String, dynamic>? options;
  Map<String, dynamic>? result;
  Map<String, dynamic>? design;
  String? first;
  String? second;
  String? message;
  bool loading = true;
  bool comparing = false;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    setState(() {
      loading = true;
      message = null;
    });
    try {
      final data = await widget.request(renderEndpoint, '/curing-designs');
      final designs = (data['designs'] as List).cast<Map<String, dynamic>>();
      final regimes = (data['regimes'] as Map).cast<String, String>();
      if (designs.isEmpty || regimes.length < 2) {
        throw const ServiceException('No hay diseños comparables disponibles.');
      }
      if (!mounted) return;
      setState(() {
        options = data;
        first = regimes.keys.first;
        second = regimes.keys.elementAt(1);
        selectDesign(designs.first);
      });
    } on ServiceException catch (error) {
      if (mounted) setState(() => message = error.message);
    } catch (_) {
      if (mounted)
        setState(
          () => message = 'No se pudo cargar el catálogo de laboratorio.',
        );
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  void selectDesign(Map<String, dynamic> value) {
    design = value;
    final ages = (value['ages_days'] as List).cast<num>();
    age.text = formatNumber(ages.contains(28) ? 28 : ages.first);
    result = null;
    message = null;
  }

  Future<void> compare() async {
    final days = double.tryParse(age.text.trim().replaceAll(',', '.'));
    if (days == null || !days.isFinite || days <= 0 || first == second) {
      setState(
        () => message =
            'Ingresa una edad positiva y elige dos regímenes distintos.',
      );
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      comparing = true;
      result = null;
      message = null;
    });
    try {
      final data = await widget.request(
        renderEndpoint,
        '/compare-curing',
        body: {
          'design': design!['id'] as String,
          'age_days': days,
          'regime_a': first!,
          'regime_b': second!,
        },
      );
      if (mounted) setState(() => result = data);
    } on ServiceException catch (error) {
      if (mounted) setState(() => message = error.message);
    } catch (_) {
      if (mounted)
        setState(() => message = 'El servicio no respondió. Intenta de nuevo.');
    } finally {
      if (mounted) setState(() => comparing = false);
    }
  }

  String formatNumber(num value) =>
      value.toString().replaceFirst(RegExp(r'\.0$'), '').replaceFirst('.', ',');

  String designLabel(Map<String, dynamic> entry) {
    final family = switch (entry['family']) {
      'I_II' => 'Tipo I/II',
      'III_A' => 'Tipo III-A',
      'III_B' => 'Tipo III-B',
      'CSA_B' => 'CSA-B',
      final value => value.toString(),
    };
    final variant = entry['variant'] == 'objetivo'
        ? 'Objetivo'
        : '+10 % de agua';
    return '$family · $variant';
  }

  DropdownButtonFormField<String> regimeField(
    String label,
    String? value,
    Map<String, String> regimes,
    ValueChanged<String?> change,
  ) => DropdownButtonFormField<String>(
    initialValue: value,
    decoration: InputDecoration(labelText: label),
    items: [
      for (final entry in regimes.entries)
        DropdownMenuItem(value: entry.key, child: Text(entry.value)),
    ],
    onChanged: comparing
        ? null
        : (value) => setState(() {
            change(value);
            result = null;
            message = null;
          }),
  );

  @override
  void dispose() {
    age.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final catalog = options;
    final selected = design;
    final response = result;
    return Scaffold(
      appBar: AppBar(title: const Text('Comparar escenarios de curado')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            const Text(
              'Compara dos regímenes ensayados con la misma mezcla y edad.',
            ),
            if (catalog != null && selected != null) ...[
              DropdownButtonFormField<String>(
                initialValue: selected['id'] as String,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Diseño ensayado'),
                items: [
                  for (final entry
                      in (catalog['designs'] as List)
                          .cast<Map<String, dynamic>>())
                    DropdownMenuItem(
                      value: entry['id'] as String,
                      child: Text(designLabel(entry)),
                    ),
                ],
                onChanged: comparing
                    ? null
                    : (id) => setState(() {
                        final entries = (catalog['designs'] as List)
                            .cast<Map<String, dynamic>>();
                        selectDesign(
                          entries.firstWhere((entry) => entry['id'] == id),
                        );
                      }),
              ),
              ExpansionTile(
                title: const Text('Dosificación del ensayo (kg/m³)'),
                children: [
                  for (final entry in (selected['mix_kg_m3'] as Map).entries)
                    ListTile(
                      dense: true,
                      title: Text(entry.key.toString().replaceAll('_', ' ')),
                      trailing: Text(
                        entry.value is num
                            ? formatNumber(entry.value as num)
                            : 'Sin dato',
                      ),
                    ),
                ],
              ),
              TextField(
                controller: age,
                enabled: !comparing,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(labelText: 'Edad (días)'),
                onChanged: (_) => setState(() {
                  result = null;
                  message = null;
                }),
              ),
              Text(
                'Edades comparables: ${(selected['ages_days'] as List).cast<num>().map(formatNumber).join(' · ')} días',
              ),
              regimeField(
                'Régimen A',
                first,
                (catalog['regimes'] as Map).cast<String, String>(),
                (value) => first = value,
              ),
              regimeField(
                'Régimen B',
                second,
                (catalog['regimes'] as Map).cast<String, String>(),
                (value) => second = value,
              ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: comparing ? null : compare,
                child: const Text('Comparar regímenes'),
              ),
            ] else if (!loading)
              OutlinedButton(onPressed: load, child: const Text('Reintentar')),
            if (loading || comparing) const LinearProgressIndicator(),
            if (message != null) Text(message!),
            if (response != null) ...[
              Text(
                'MPa medidos en laboratorio',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              for (final regime
                  in (response['regimes'] as List).cast<Map<String, dynamic>>())
                ListTile(
                  title: Text(regime['label'] as String),
                  subtitle: Text('Pares ensayados: ${regime['pairs']}'),
                  trailing: Text(mpa(regime)),
                ),
              ListTile(
                title: const Text('Diferencia B − A'),
                trailing: Text(mpa({'mpa': response['difference_mpa']})),
              ),
              Text('Fuente · ${response['source']['title']}'),
              for (final limitation
                  in (response['limitations'] as List).cast<String>())
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(limitation),
                ),
            ],
            if (widget.weather != null) ...[
              const SizedBox(height: 20),
              widget.weather!,
            ],
          ],
        ),
      ),
    );
  }
}

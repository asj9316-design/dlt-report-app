- name: Write DLT report lib/main.dart
        run: |
          cat << 'EOF' > lib/main.dart
          import 'dart:async';
          import 'dart:convert';
          import 'dart:io';
          import 'package:flutter/material.dart';
          import 'package:flutter/services.dart';
          import 'package:intl/intl.dart';
          import 'package:shared_preferences/shared_preferences.dart';

          void main() {
            runApp(const DltReportApp());
          }

          class DltReportApp extends StatelessWidget {
            const DltReportApp({super.key});

            @override
            Widget build(BuildContext context) {
              return MaterialApp(
                title: 'DLT 카톡 보고서 생성기',
                debugShowCheckedModeBanner: false,
                theme: ThemeData(
                  colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF1E3A8A)),
                  useMaterial3: true,
                  inputDecorationTheme: const InputDecorationTheme(
                    border: OutlineInputBorder(),
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  ),
                ),
                home: const ReportHomeScreen(),
              );
            }
          }

          class ReportUtils {
            static String truncate2(double value) {
              double shifted = double.parse((value * 100).toStringAsFixed(6));
              double truncated = shifted.truncateToDouble() / 100.0;
              return truncated.toStringAsFixed(2);
            }

            static String psiToKgf(double psi) {
              double kgf = psi * 0.070306957964;
              return truncate2(kgf);
            }

            static double parseDouble(String text) {
              return double.tryParse(text.trim()) ?? 0.0;
            }

            static String formatKoreanDateTime(DateTime dt) {
              String yy = (dt.year % 100).toString().padLeft(2, '0');
              String mm = dt.month.toString().padLeft(2, '0');
              String dd = dt.day.toString().padLeft(2, '0');
              String hh = dt.hour.toString().padLeft(2, '0');
              String min = dt.minute.toString().padLeft(2, '0');
              return '$yy년 $mm월 $dd일 $hh시 $min분';
            }
          }

          class SiteLocationInfo {
            final String name;
            final double lat;
            final double lon;

            const SiteLocationInfo({
              required this.name,
              required this.lat,
              required this.lon,
            });
          }

          class KmaWeatherService {
            static const List<SiteLocationInfo> presetSites = [
              SiteLocationInfo(name: '용인 원삼 (SK하이닉스)', lat: 37.1636, lon: 127.3144),
              SiteLocationInfo(name: '용인 기흥·처인', lat: 37.2343, lon: 127.2013),
              SiteLocationInfo(name: '평택 고덕 (삼성전자)', lat: 37.0436, lon: 127.0589),
              SiteLocationInfo(name: '화성 동탄·반월', lat: 37.2144, lon: 127.0736),
              SiteLocationInfo(name: '이천 부발 (SK하이닉스)', lat: 37.2464, lon: 127.4886),
              SiteLocationInfo(name: '청주 오창·흥덕', lat: 36.6424, lon: 127.4289),
              SiteLocationInfo(name: '천안·아산 (탕정)', lat: 36.7997, lon: 127.0608),
              SiteLocationInfo(name: '구미 국가산단', lat: 36.1195, lon: 128.3446),
              SiteLocationInfo(name: '여수 국가산단', lat: 34.8117, lon: 127.6744),
              SiteLocationInfo(name: '서울·수도권', lat: 37.5665, lon: 126.9780),
            ];

            static final Map<String, Map<int, double>> _dailyHourlyCache = {};

            static Future> fetchHourlyTemperatures(SiteLocationInfo site, DateTime date) async {
              final dateStr = DateFormat('yyyy-MM-dd').format(date);
              final cacheKey = '${site.name}_$dateStr';

              if (_dailyHourlyCache.containsKey(cacheKey) && _dailyHourlyCache[cacheKey]!.isNotEmpty) {
                return _dailyHourlyCache[cacheKey]!;
              }

              final uri = Uri.parse(
                'https://api.open-meteo.com/v1/forecast'
                '?latitude=${site.lat}'
                '&longitude=${site.lon}'
                '&hourly=temperature_2m'
                '&models=kma_seamless'
                '&timezone=Asia%2FSeoul'
                '&start_date=$dateStr'
                '&end_date=$dateStr',
              );

              final client = HttpClient();
              client.connectionTimeout = const Duration(seconds: 8);
              try {
                final request = await client.getUrl(uri).timeout(const Duration(seconds: 8));
                final response = await request.close().timeout(const Duration(seconds: 8));
                if (response.statusCode != 200) {
                  throw Exception('기상청 데이터 응답 오류 (${response.statusCode})');
                }

                final responseBody = await response.transform(utf8.decoder).join();
                final decoded = jsonDecode(responseBody) as Map<String, dynamic>;
                final hourly = decoded['hourly'] as Map<String, dynamic>?;
                if (hourly == null) return {};

                final times = (hourly['time'] as List<dynamic>).cast<String>();
                final temps = hourly['temperature_2m'] as List<dynamic>;

                final Map<int, double> hourMap = {};
                for (int i = 0; i < times.length; i++) {
                  if (i >= temps.length || temps[i] == null) continue;
                  final parts = times[i].split('T');
                  if (parts.length == 2) {
                    final hm = parts[1].split(':');
                    final h = int.tryParse(hm[0]);
                    if (h != null) {
                      hourMap[h] = (temps[i] as num).toDouble();
                    }
                  }
                }

                if (hourMap.isNotEmpty) {
                  _dailyHourlyCache[cacheKey] = hourMap;
                }
                return hourMap;
              } finally {
                client.close();
              }
            }

            static double? interpolateTempForTime(Map<int, double> hourMap, String hhmm) {
              final m = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(hhmm.trim());
              if (m == null) return null;

              int hour = int.tryParse(m.group(1)!) ?? -1;
              int minute = int.tryParse(m.group(2)!) ?? -1;
              if (hour < 0 || hour > 23 || minute < 0 || minute > 59) return null;

              final t0 = hourMap[hour];
              if (t0 == null) return null;

              if (minute == 0 || hour == 23 || !hourMap.containsKey(hour + 1)) {
                return double.parse(t0.toStringAsFixed(1));
              }

              final t1 = hourMap[hour + 1]!;
              final interpolated = t0 + (t1 - t0) * (minute / 60.0);
              return double.parse(interpolated.toStringAsFixed(1));
            }
          }

          class DailyWorkItem {
            final String manager;
            final String company;
            final String dltNo;
            final String location;
            final String process;
            final List<String> detailLines;
            final String summaryLine;

            DailyWorkItem({
              required this.manager,
              required this.company,
              required this.dltNo,
              required this.location,
              required this.process,
              required this.detailLines,
              required this.summaryLine,
            });
          }

          class DailyReportParser {
            static List<DailyWorkItem> parse(String rawText) {
              List<DailyWorkItem> items = [];
              final lines = rawText.split(RegExp(r'\r?\n')).map((e) => e.trim()).toList();

              String currentCompany = '';
              String currentProcess = '';
              bool inFacilitySection = false;
              List<String> currentBlock = [];

              void processBlock(List<String> block) {
                if (block.isEmpty) return;

                String firstLine = block.first
                    .replaceAll('🔸️', '')
                    .replaceAll('🔸', '')
                    .trim();

                String location = firstLine;
                String dltNo = '';

                final dltMatches = RegExp(r'\(([0-9]+[a-zA-Z]*)\)').allMatches(firstLine).toList();
                if (dltMatches.isNotEmpty) {
                  final lastMatch = dltMatches.last;
                  dltNo = lastMatch.group(1) ?? '';
                  location = firstLine.substring(0, lastMatch.start).trim();
                }

                List<String> managers = [];
                List<String> extractedLines = [];

                for (int i = 1; i < block.length; i++) {
                  String subLine = block[i];
                  final personMatch = RegExp(r'(?:인원배치|테스트\s*예정)\s*\(([^)]+)\)').firstMatch(subLine);
                  if (personMatch != null) {
                    String rawNames = personMatch.group(1) ?? '';
                    managers.addAll(
                      rawNames
                          .split(RegExp(r'[,./\s]+'))
                          .map((e) => e.trim())
                          .where((e) => e.isNotEmpty),
                    );
                  } else if (!subLine.startsWith('인원배치') &&
                      !subLine.startsWith('테스트') &&
                      !subLine.startsWith('에서 ') &&
                      !subLine.startsWith('CUB BSGS') &&
                      !subLine.startsWith('(차주')) {
                    String cleanedLine = subLine
                        .replaceAll(RegExp(r'\s*(자체\s*완/본\s*시작|자체\s*완|본\s*시작|완료|예정).*$'), '')
                        .trim();
                    if (cleanedLine.isNotEmpty) {
                      extractedLines.add(cleanedLine);
                    }
                  }
                }

                for (String mgr in managers) {
                  items.add(DailyWorkItem(
                    manager: mgr,
                    company: currentCompany,
                    dltNo: dltNo,
                    location: location,
                    process: currentProcess,
                    detailLines: extractedLines,
                    summaryLine: extractedLines.isNotEmpty ? extractedLines.first : '',
                  ));
                }
              }

              for (String line in lines) {
                if (line.isEmpty) continue;

                if (line.startsWith('■')) {
                  processBlock(currentBlock);
                  currentBlock = [];

                  String header = line.replaceFirst('■', '').trim();
                  header = header.replaceAll(RegExp(r'\(\d+대\).*$'), '').trim();

                  if (header.contains('작업 일보')) continue;

                  if (header == '설비') {
                    inFacilitySection = true;
                    currentProcess = '설비';
                    currentCompany = '';
                  } else {
                    inFacilitySection = false;
                    final parts = header.split(RegExp(r'\s+'));
                    if (parts.length >= 2) {
                      currentCompany = parts[0];
                      currentProcess = parts.sublist(1).join(' ');
                    } else {
                      currentCompany = header;
                      currentProcess = header;
                    }
                  }
                  continue;
                }

                if (inFacilitySection && !line.startsWith('🔸') && RegExp(r'^.+\(\d+대\)').hasMatch(line)) {
                  processBlock(currentBlock);
                  currentBlock = [];
                  currentCompany = line.replaceAll(RegExp(r'\(\d+대\).*$'), '').trim();
                  currentProcess = '설비';
                  continue;
                }

                if (line.startsWith('🔸')) {
                  processBlock(currentBlock);
                  currentBlock = [line];
                } else if (currentBlock.isNotEmpty) {
                  currentBlock.add(line);
                }
              }

              processBlock(currentBlock);
              return items;
            }
          }

          class LeakTestLineEntry {
            TextEditingController lineNameCtrl;
            TextEditingController startPsiCtrl;
            DateTime startDate;
            TextEditingController startHourCtrl;
            TextEditingController startMinCtrl;
            TextEditingController durationMinCtrl;

            TextEditingController endPsiCtrl;
            String result;

            LeakTestLineEntry({
              String lineName = '',
              String startPsi = '',
              DateTime? date,
              String startHour = '',
              String startMin = '',
              String durationMin = '30',
              String endPsi = '',
              this.result = 'PASS',
            })  : lineNameCtrl = TextEditingController(text: lineName),
                  startPsiCtrl = TextEditingController(text: startPsi),
                  startDate = date ?? DateTime.now(),
                  startHourCtrl = TextEditingController(text: startHour),
                  startMinCtrl = TextEditingController(text: startMin),
                  durationMinCtrl = TextEditingController(text: durationMin),
                  endPsiCtrl = TextEditingController(text: endPsi);

            DateTime getStartDateTime() {
              int h = int.tryParse(startHourCtrl.text.trim()) ?? 0;
              int m = int.tryParse(startMinCtrl.text.trim()) ?? 0;
              return DateTime(startDate.year, startDate.month, startDate.day, h, m);
            }

            void dispose() {
              lineNameCtrl.dispose();
              startPsiCtrl.dispose();
              startHourCtrl.dispose();
              startMinCtrl.dispose();
              durationMinCtrl.dispose();
              endPsiCtrl.dispose();
            }
          }

          class PressureLogRow {
            TextEditingController timeCtrl;
            TextEditingController pressureCtrl;
            TextEditingController noteCtrl;

            PressureLogRow({String time = '', String pressure = '', String note = ''})
                : timeCtrl = TextEditingController(text: time),
                  pressureCtrl = TextEditingController(text: pressure),
                  noteCtrl = TextEditingController(text: note);

            void dispose() {
              timeCtrl.dispose();
              pressureCtrl.dispose();
              noteCtrl.dispose();
            }
          }

          class LogLineEntry {
            TextEditingController ptNoCtrl;
            TextEditingController lineNameCtrl;
            List<PressureLogRow> pressureLogs;
            TextEditingController commentCtrl;

            LogLineEntry({
              String ptNo = '',
              String lineName = '',
              List<PressureLogRow>? logs,
              String comment = '',
            })  : ptNoCtrl = TextEditingController(text: ptNo),
                  lineNameCtrl = TextEditingController(text: lineName),
                  pressureLogs = logs ?? [],
                  commentCtrl = TextEditingController(text: comment);

            void dispose() {
              ptNoCtrl.dispose();
              lineNameCtrl.dispose();
              commentCtrl.dispose();
              for (var row in pressureLogs) {
                row.dispose();
              }
            }
          }

          class TempLogRow {
            TextEditingController timeCtrl;
            TextEditingController tempCtrl;
            Timer? debounceTimer;

            TempLogRow({String time = '', String temp = ''})
                : timeCtrl = TextEditingController(text: time),
                  tempCtrl = TextEditingController(text: temp);

            void dispose() {
              debounceTimer?.cancel();
              timeCtrl.dispose();
              tempCtrl.dispose();
            }
          }

          class ReportHomeScreen extends StatefulWidget {
            const ReportHomeScreen({super.key});

            @override
            State<ReportHomeScreen> createState() => _ReportHomeScreenState();
          }

          class _ReportHomeScreenState extends State<ReportHomeScreen> with SingleTickerProviderStateMixin {
            late TabController _tabController;

            String _saveFolderPath = '/storage/emulated/0/Documents/DLT_보고서';
            SiteLocationInfo _selectedSite = KmaWeatherService.presetSites.first;
            bool _isFetchingWeather = false;

            String _rawDailyReport = '';
            List<DailyWorkItem> _parsedWorkItems = [];
            final TextEditingController _managerSearchCtrl = TextEditingController();
            List<DailyWorkItem> _matchedItems = [];
            int _selectedMatchIndex = 0;

            final TextEditingController _companyCtrl = TextEditingController(text: '중원');
            final TextEditingController _dltNoCtrl = TextEditingController(text: '223');
            final TextEditingController _locationCtrl = TextEditingController(text: 'CUB 1F X19 Y05');
            final TextEditingController _processCtrl = TextEditingController(text: 'PCW');
            final TextEditingController _summaryLineCtrl = TextEditingController(text: "PCW20'R-2D");

            List<TextEditingController> _workDetailLineCtrls = [];
            final TextEditingController _workContentCtrl = TextEditingController(
              text: '중원 관리자 오늘 13:00 자체 Test 진행 요청. 관리자님 직접 통화 요망.',
            );

            final TextEditingController _testTypeCtrl = TextEditingController(text: '자체 1차 Test');
            List<LeakTestLineEntry> _testEntries = [];
            int _activeTestEntryIndex = 0;

            final TextEditingController _priorLogPasteCtrl = TextEditingController();
            List<LogLineEntry> _logEntries = [];
            int _activeLogEntryIndex = 0;
            List<TempLogRow> _tempLogs = [
              TempLogRow(time: '13:00', temp: '16.0'),
              TempLogRow(time: '13:30', temp: '16.0'),
            ];

            @override
            void initState() {
              super.initState();
              _tabController = TabController(length: 4, vsync: this);
              _initDefaultLines(["PCW20'R-2D", "PCW20’R-2C", "PCW20’R-2F"]);
              _addTestEntry(
                lineName: "PCW20'R-2D",
                startPsi: '134.71',
                startHour: '13',
                startMin: '40',
                durationMin: '30',
                endPsi: '134.83',
              );
              _addLogEntry(
                ptNo: '05',
                lineName: "PCW20'R-2D",
                initialLogs: [
                  PressureLogRow(time: '13:00', pressure: '134.69', note: '승압완료'),
                  PressureLogRow(time: '13:05', pressure: '134.69'),
                ],
                comment: '안정화 중',
              );
              _loadSavedPreferences();

              for (var ctrl in [
                _companyCtrl,
                _dltNoCtrl,
                _locationCtrl,
                _processCtrl,
                _summaryLineCtrl,
                _workContentCtrl,
                _testTypeCtrl,
              ]) {
                ctrl.addListener(() {
                  if (mounted) setState(() {});
                });
              }
            }

            Future<void> _autoFillTemperatureForRow(TempLogRow row, {bool showError = false}) async {
              final timeStr = row.timeCtrl.text.trim();
              if (!RegExp(r'^\d{1,2}:\d{2}$').hasMatch(timeStr)) return;

              if (mounted) setState(() => _isFetchingWeather = true);
              try {
                final hourMap = await KmaWeatherService.fetchHourlyTemperatures(_selectedSite, DateTime.now());
                final tempVal = KmaWeatherService.interpolateTempForTime(hourMap, timeStr);
                if (tempVal != null && mounted) {
                  setState(() {
                    row.tempCtrl.text = tempVal.toStringAsFixed(1);
                  });
                }
              } catch (e) {
                if (showError && mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('기상청 기온 조회 실패: 인터넷 연결을 확인하세요. ($e)')),
                  );
                }
              } finally {
                if (mounted) setState(() => _isFetchingWeather = false);
              }
            }

            Future<void> _refreshAllTemperatures({bool showFeedback = true}) async {
              if (_tempLogs.isEmpty) return;
              if (mounted) setState(() => _isFetchingWeather = true);
              try {
                final hourMap = await KmaWeatherService.fetchHourlyTemperatures(_selectedSite, DateTime.now());
                int updatedCount = 0;
                if (mounted) {
                  setState(() {
                    for (var row in _tempLogs) {
                      final tempVal = KmaWeatherService.interpolateTempForTime(hourMap, row.timeCtrl.text);
                      if (tempVal != null) {
                        row.tempCtrl.text = tempVal.toStringAsFixed(1);
                        updatedCount++;
                      }
                    }
                  });
                }
                if (showFeedback && mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text('${_selectedSite.name} 기상청 기온 반영 완료 ($updatedCount건)'),
                      duration: const Duration(seconds: 2),
                      backgroundColor: const Color(0xFF1E3A8A),
                    ),
                  );
                }
              } catch (e) {
                if (showFeedback && mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('기상청 기온 조회에 실패했습니다. 네트워크 상태를 확인해 주세요.')),
                  );
                }
              } finally {
                if (mounted) setState(() => _isFetchingWeather = false);
              }
            }

            Future<void> _resetAllVariables({bool clearDailyReport = false}) async {
              final now = DateTime.now();
              final curHour = now.hour.toString().padLeft(2, '0');
              final curMin = now.minute.toString().padLeft(2, '0');

              if (clearDailyReport) {
                final prefs = await SharedPreferences.getInstance();
                await prefs.remove('daily_report_raw');
              }

              if (!mounted) return;
              setState(() {
                if (clearDailyReport) {
                  _rawDailyReport = '';
                  _parsedWorkItems = [];
                }

                _managerSearchCtrl.clear();
                _matchedItems = [];
                _selectedMatchIndex = 0;
                _companyCtrl.clear();
                _dltNoCtrl.clear();
                _locationCtrl.clear();
                _processCtrl.clear();
                _summaryLineCtrl.clear();

                _initDefaultLines(['']);
                _workContentCtrl.clear();

                for (var e in _testEntries) {
                  e.dispose();
                }
                _testEntries = [];
                _testTypeCtrl.text = '자체 1차 Test';

                final initialEntry = LeakTestLineEntry(
                  lineName: '',
                  startPsi: '',
                  date: now,
                  startHour: curHour,
                  startMin: curMin,
                  durationMin: '30',
                  endPsi: '',
                  result: 'PASS',
                );
                _attachEntryListeners(initialEntry);
                _testEntries.add(initialEntry);
                _activeTestEntryIndex = 0;

                for (var le in _logEntries) {
                  le.dispose();
                }
                _logEntries = [];
                final initialLogEntry = LogLineEntry(
                  ptNo: '',
                  lineName: '',
                  logs: [PressureLogRow(time: '$curHour:$curMin', pressure: '', note: '')],
                  comment: '',
                );
                _attachLogEntryListeners(initialLogEntry);
                _logEntries.add(initialLogEntry);
                _activeLogEntryIndex = 0;

                _priorLogPasteCtrl.clear();
                for (var tr in _tempLogs) {
                  tr.dispose();
                }
                _tempLogs = [
                  TempLogRow(time: '$curHour:$curMin', temp: ''),
                ];
              });

              if (_tempLogs.isNotEmpty) {
                _autoFillTemperatureForRow(_tempLogs.first, showError: false);
              }

              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    clearDailyReport
                        ? '모든 입력값과 작업일보 데이터가 초기화되었습니다.'
                        : '모든 입력 변수가 초기화되었습니다. (현장지역 및 저장폴더 유지)',
                  ),
                  backgroundColor: const Color(0xFF1E3A8A),
                ),
              );
            }

            void _showResetConfirmDialog() {
              bool alsoClearDailyReport = false;
              showDialog(
                context: context,
                builder: (ctx) => StatefulBuilder(
                  builder: (ctx, setDialogState) => AlertDialog(
                    title: const Row(
                      children: [
                        Icon(Icons.refresh, color: Color(0xFF1E3A8A)),
                        SizedBox(width: 8),
                        Text('입력 변수 초기화', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                      ],
                    ),
                    content: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          '현재 작성 중인 업체명, DLT번호, 라인명, 압력, 시간 및 로그 입력값을 모두 초기화하시겠습니까? (선택된 현장 지역과 저장 폴더 경로는 유지됩니다.)',
                          style: TextStyle(fontSize: 13),
                        ),
                        const SizedBox(height: 12),
                        CheckboxListTile(
                          contentPadding: EdgeInsets.zero,
                          controlAffinity: ListTileControlAffinity.leading,
                          dense: true,
                          title: const Text('등록된 당일 작업일보도 함께 삭제', style: TextStyle(fontSize: 13)),
                          value: alsoClearDailyReport,
                          onChanged: (val) {
                            setDialogState(() {
                              alsoClearDailyReport = val ?? false;
                            });
                          },
                        ),
                      ],
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.of(ctx).pop(),
                        child: const Text('취소'),
                      ),
                      ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.red.shade700,
                          foregroundColor: Colors.white,
                        ),
                        onPressed: () {
                          Navigator.of(ctx).pop();
                          _resetAllVariables(clearDailyReport: alsoClearDailyReport);
                        },
                        child: const Text('초기화 실행'),
                      ),
                    ],
                  ),
                ),
              );
            }

            void _attachEntryListeners(LeakTestLineEntry entry) {
              for (var c in [
                entry.lineNameCtrl,
                entry.startPsiCtrl,
                entry.startHourCtrl,
                entry.startMinCtrl,
                entry.durationMinCtrl,
                entry.endPsiCtrl,
              ]) {
                c.addListener(() {
                  if (mounted) setState(() {});
                });
              }
            }

            void _attachLogEntryListeners(LogLineEntry entry) {
              entry.ptNoCtrl.addListener(() {
                if (mounted) setState(() {});
              });
              entry.lineNameCtrl.addListener(() {
                if (mounted) setState(() {});
              });
              entry.commentCtrl.addListener(() {
                if (mounted) setState(() {});
              });
            }

            void _addLogEntry({
              String? ptNo,
              String? lineName,
              List<PressureLogRow>? initialLogs,
              String? comment,
            }) {
              String defaultName = lineName ?? '';
              if (defaultName.isEmpty) {
                final candidates = _getAvailableLineCandidates();
                final unused = candidates.where((c) => !_logEntries.any((e) => e.lineNameCtrl.text.trim() == c)).toList();
                if (unused.isNotEmpty) {
                  defaultName = unused.first;
                } else if (candidates.isNotEmpty) {
                  defaultName = candidates.first;
                }
              }

              String defaultPt = ptNo ?? '';
              if (defaultPt.isEmpty && _logEntries.isNotEmpty) {
                final lastPtStr = _logEntries.last.ptNoCtrl.text.trim();
                final lastPtNum = int.tryParse(lastPtStr);
                if (lastPtNum != null) {
                  defaultPt = (lastPtNum + 1).toString().padLeft(lastPtStr.length, '0');
                }
              }

              final now = DateTime.now();
              final curTime = '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';

              List<PressureLogRow> logs = initialLogs ??
                  [
                    if (_logEntries.isNotEmpty && _logEntries.last.pressureLogs.isNotEmpty)
                      ..._logEntries.last.pressureLogs.map(
                        (r) => PressureLogRow(time: r.timeCtrl.text, pressure: '', note: r.noteCtrl.text),
                      )
                    else
                      PressureLogRow(time: curTime, pressure: '', note: '승압완료'),
                  ];

              String defaultComment = comment ?? (_logEntries.isNotEmpty ? _logEntries.last.commentCtrl.text : '안정화 중');

              final entry = LogLineEntry(
                ptNo: defaultPt,
                lineName: defaultName,
                logs: logs,
                comment: defaultComment,
              );
              _attachLogEntryListeners(entry);

              setState(() {
                _logEntries.add(entry);
                _activeLogEntryIndex = _logEntries.length - 1;
                if (defaultName.isNotEmpty) {
                  _summaryLineCtrl.text = defaultName;
                }
              });
            }

            void _removeLogEntry(int index) {
              if (_logEntries.length <= 1) return;
              setState(() {
                _logEntries[index].dispose();
                _logEntries.removeAt(index);
                if (_activeLogEntryIndex >= _logEntries.length) {
                  _activeLogEntryIndex = _logEntries.length - 1;
                }
              });
            }

            void _addTestEntry({
              String? lineName,
              String? startPsi,
              String? startHour,
              String? startMin,
              String? durationMin,
              String? endPsi,
            }) {
              String defaultName = lineName ?? '';
              if (defaultName.isEmpty) {
                final candidates = _getAvailableLineCandidates();
                final unused = candidates.where((c) => !_testEntries.any((e) => e.lineNameCtrl.text.trim() == c)).toList();
                if (unused.isNotEmpty) {
                  defaultName = unused.first;
                } else if (candidates.isNotEmpty) {
                  defaultName = candidates.first;
                }
              }

              final prev = _testEntries.isNotEmpty ? _testEntries.last : null;
              final now = DateTime.now();
              final entry = LeakTestLineEntry(
                lineName: defaultName,
                startPsi: startPsi ?? prev?.startPsiCtrl.text ?? '',
                date: prev?.startDate ?? now,
                startHour: startHour ?? prev?.startHourCtrl.text ?? now.hour.toString().padLeft(2, '0'),
                startMin: startMin ?? prev?.startMinCtrl.text ?? now.minute.toString().padLeft(2, '0'),
                durationMin: durationMin ?? prev?.durationMinCtrl.text ?? '30',
                endPsi: endPsi ?? prev?.endPsiCtrl.text ?? '',
              );
              _attachEntryListeners(entry);

              setState(() {
                _testEntries.add(entry);
                _activeTestEntryIndex = _testEntries.length - 1;
                if (defaultName.isNotEmpty) {
                  _summaryLineCtrl.text = defaultName;
                }
              });
            }

            void _removeTestEntry(int index) {
              if (_testEntries.length <= 1) return;
              setState(() {
                _testEntries[index].dispose();
                _testEntries.removeAt(index);
                if (_activeTestEntryIndex >= _testEntries.length) {
                  _activeTestEntryIndex = _testEntries.length - 1;
                }
              });
            }

            void _initDefaultLines(List<String> lines) {
              for (var c in _workDetailLineCtrls) {
                c.dispose();
              }
              _workDetailLineCtrls = lines.map((l) {
                final c = TextEditingController(text: l);
                c.addListener(() {
                  if (mounted) setState(() {});
                });
                return c;
              }).toList();
            }

            void _addNewLineName(String newLine, {bool selectImmediately = true}) {
              final trimmed = newLine.trim();
              if (trimmed.isEmpty) return;

              setState(() {
                final exists = _workDetailLineCtrls.any((c) => c.text.trim() == trimmed);
                if (!exists) {
                  if (_workDetailLineCtrls.length == 1 && _workDetailLineCtrls.first.text.trim().isEmpty) {
                    _workDetailLineCtrls.first.text = trimmed;
                  } else {
                    final c = TextEditingController(text: trimmed);
                    c.addListener(() {
                      if (mounted) setState(() {});
                    });
                    _workDetailLineCtrls.add(c);
                  }
                }
                if (selectImmediately) {
                  _applySelectedLineToActiveTarget(trimmed);
                }
              });
            }

            void _applySelectedLineToActiveTarget(String lineName) {
              _summaryLineCtrl.text = lineName;
              if (_testEntries.isNotEmpty) {
                int targetIdx = _activeTestEntryIndex.clamp(0, _testEntries.length - 1);
                _testEntries[targetIdx].lineNameCtrl.text = lineName;
              }
              if (_logEntries.isNotEmpty) {
                int logTargetIdx = _activeLogEntryIndex.clamp(0, _logEntries.length - 1);
                _logEntries[logTargetIdx].lineNameCtrl.text = lineName;
              }
            }

            void _removeLineName(String targetLine) {
              setState(() {
                for (int i = _workDetailLineCtrls.length - 1; i >= 0; i--) {
                  if (_workDetailLineCtrls[i].text.trim() == targetLine) {
                    _workDetailLineCtrls[i].dispose();
                    _workDetailLineCtrls.removeAt(i);
                  }
                }
                if (_workDetailLineCtrls.isEmpty) {
                  final emptyCtrl = TextEditingController();
                  emptyCtrl.addListener(() {
                    if (mounted) setState(() {});
                  });
                  _workDetailLineCtrls.add(emptyCtrl);
                }
                if (_summaryLineCtrl.text.trim() == targetLine) {
                  final remaining = _getAvailableLineCandidates();
                  _summaryLineCtrl.text = remaining.isNotEmpty ? remaining.first : '';
                }
              });
            }

            void _showAddLineDialog() {
              final inputCtrl = TextEditingController();
              showDialog(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: const Text('새 라인명 추가', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                  content: TextField(
                    controller: inputCtrl,
                    autofocus: true,
                    decoration: const InputDecoration(
                      labelText: '라인명 입력',
                      hintText: "예: PCW20'R-2G",
                    ),
                    onSubmitted: (val) {
                      _addNewLineName(val, selectImmediately: true);
                      Navigator.of(ctx).pop();
                    },
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.of(ctx).pop(),
                      child: const Text('취소'),
                    ),
                    ElevatedButton(
                      onPressed: () {
                        _addNewLineName(inputCtrl.text, selectImmediately: true);
                        Navigator.of(ctx).pop();
                      },
                      child: const Text('추가 및 선택'),
                    ),
                  ],
                ),
              );
            }

            List<String> _getAvailableLineCandidates() {
              final candidates = <String>{};
              for (var ctrl in _workDetailLineCtrls) {
                final text = ctrl.text.trim();
                if (text.isNotEmpty) {
                  candidates.add(text);
                }
              }
              return candidates.toList();
            }

            Future<void> _loadSavedPreferences() async {
              final prefs = await SharedPreferences.getInstance();
              if (!mounted) return;
              final savedSiteName = prefs.getString('selected_site_name');
              final matchedSite = KmaWeatherService.presetSites.firstWhere(
                (s) => s.name == savedSiteName,
                orElse: () => KmaWeatherService.presetSites.first,
              );

              setState(() {
                _saveFolderPath = prefs.getString('save_folder_path') ?? '/storage/emulated/0/Documents/DLT_보고서';
                _selectedSite = matchedSite;
                _rawDailyReport = prefs.getString('daily_report_raw') ?? '';
                if (_rawDailyReport.isNotEmpty) {
                  _parsedWorkItems = DailyReportParser.parse(_rawDailyReport);
                }
              });
            }

            Future<void> _onSiteChanged(SiteLocationInfo? newSite) async {
              if (newSite == null) return;
              final prefs = await SharedPreferences.getInstance();
              await prefs.setString('selected_site_name', newSite.name);
              if (!mounted) return;
              setState(() {
                _selectedSite = newSite;
              });
              await _refreshAllTemperatures(showFeedback: true);
            }

            void _openFolderConfigDialog() {
              final folderCtrl = TextEditingController(text: _saveFolderPath);
              showDialog(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: const Text('내부저장소 저장 폴더 지정', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                  content: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        '핸드폰 내 파일 앱에서 확인할 경로를 지정하세요. (폴더가 없으면 저장 시 자동 생성됩니다)',
                        style: TextStyle(fontSize: 12, color: Colors.grey),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: folderCtrl,
                        decoration: const InputDecoration(
                          labelText: '저장 폴더 경로',
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        children: [
                          ActionChip(
                            label: const Text('Documents/DLT_보고서', style: TextStyle(fontSize: 11)),
                            onPressed: () => folderCtrl.text = '/storage/emulated/0/Documents/DLT_보고서',
                          ),
                          ActionChip(
                            label: const Text('Download/DLT_보고서', style: TextStyle(fontSize: 11)),
                            onPressed: () => folderCtrl.text = '/storage/emulated/0/Download/DLT_보고서',
                          ),
                        ],
                      ),
                    ],
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.of(ctx).pop(),
                      child: const Text('취소'),
                    ),
                    ElevatedButton(
                      onPressed: () async {
                        final newPath = folderCtrl.text.trim();
                        if (newPath.isNotEmpty) {
                          final prefs = await SharedPreferences.getInstance();
                          await prefs.setString('save_folder_path', newPath);
                          if (!mounted) return;
                          setState(() => _saveFolderPath = newPath);
                        }
                        if (ctx.mounted) Navigator.of(ctx).pop();
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('저장 폴더 설정 완료: $_saveFolderPath')),
                          );
                        }
                      },
                      child: const Text('저장'),
                    ),
                  ],
                ),
              );
            }

            void _openDailyReportDialog() {
              final tempCtrl = TextEditingController(text: _rawDailyReport);
              showDialog(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: const Text('당일 작업일보 등록'),
                  content: SizedBox(
                    width: double.maxFinite,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          '카톡에 올라온 작업 일보 전문을 그대로 붙여넣으세요.',
                          style: TextStyle(fontSize: 12, color: Colors.grey),
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: tempCtrl,
                          maxLines: 10,
                          decoration: const InputDecoration(
                            hintText: '■ 우리테크놀로지 작업 일보 ■ ...',
                          ),
                        ),
                      ],
                    ),
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.of(ctx).pop(),
                      child: const Text('취소'),
                    ),
                    ElevatedButton(
                      onPressed: () async {
                        final textValue = tempCtrl.text;
                        final prefs = await SharedPreferences.getInstance();
                        await prefs.setString('daily_report_raw', textValue);
                        if (!mounted) return;
                        setState(() {
                          _rawDailyReport = textValue;
                          _parsedWorkItems = DailyReportParser.parse(_rawDailyReport);
                        });
                        _applyManagerFilter(_managerSearchCtrl.text);
                        if (ctx.mounted) {
                          Navigator.of(ctx).pop();
                        }
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('작업일보 등록 완료 (인식된 담당자 배정: ${_parsedWorkItems.length}건)')),
                          );
                        }
                      },
                      child: const Text('저장 및 적용'),
                    ),
                  ],
                ),
              );
            }

            void _applyManagerFilter(String name) {
              final query = name.trim();
              if (query.isEmpty) {
                setState(() => _matchedItems = []);
                return;
              }
              final matches = _parsedWorkItems
                  .where((item) => item.manager.contains(query))
                  .toList();
              setState(() {
                _matchedItems = matches;
                _selectedMatchIndex = 0;
              });
              if (matches.isNotEmpty) {
                _bindWorkItemToFields(matches.first);
              }
            }

            void _bindWorkItemToFields(DailyWorkItem item) {
              setState(() {
                _companyCtrl.text = item.company;
                _dltNoCtrl.text = item.dltNo;
                _locationCtrl.text = item.location;
                _processCtrl.text = item.process;
                _summaryLineCtrl.text = item.summaryLine;

                _initDefaultLines(item.detailLines.isNotEmpty ? item.detailLines : ['']);

                if (_testEntries.isNotEmpty) {
                  _testEntries.first.lineNameCtrl.text = item.summaryLine;
                }
                if (_logEntries.isNotEmpty) {
                  _logEntries.first.lineNameCtrl.text = item.summaryLine;
                }
              });
            }

            String _buildWorkReportText() {
              final validLines = _workDetailLineCtrls
                  .map((c) => c.text.trim())
                  .where((t) => t.isNotEmpty)
                  .toList();

              final out = <String>[
                '업체(DLT번호) : ${_companyCtrl.text.trim()}(${_dltNoCtrl.text.trim()})',
                '위치 : ${_locationCtrl.text.trim()}',
                '공정명 : ${_processCtrl.text.trim()}',
              ];

              if (validLines.isEmpty) {
                out.add('라인명 : ');
              } else {
                out.add('라인명 : ${validLines.first}');
                for (int i = 1; i < validLines.length; i++) {
                  out.add('             ${validLines[i]}');
                }
              }

              out.add('');
              out.add('작업내용 : ${_workContentCtrl.text.trim()}');
              return out.join(String.fromCharCode(10));
            }

            String _buildStartReportText() {
              final out = <String>[
                'DLT Leak Test (${_testTypeCtrl.text.trim()})',
                '',
                '           -시작 보고-',
                '',
                '공정명 : ${_processCtrl.text.trim()}',
                '',
                '위    치 : ${_locationCtrl.text.trim()}',
                '',
                'DLT-${_dltNoCtrl.text.trim()}',
              ];

              for (var entry in _testEntries) {
                double startPsiRaw = ReportUtils.parseDouble(entry.startPsiCtrl.text);
                String startPsiStr = ReportUtils.truncate2(startPsiRaw);
                String startKgfStr = ReportUtils.psiToKgf(ReportUtils.parseDouble(startPsiStr));

                DateTime startDt = entry.getStartDateTime();
                String startDtStr = ReportUtils.formatKoreanDateTime(startDt);
                String durStr = entry.durationMinCtrl.text.trim();

                out.add('');
                out.add('라 \u2006인 \u2006명 \u2006: ${entry.lineNameCtrl.text.trim()}');
                out.add('시작 압력 : ${startKgfStr}kgf/cm2 (${startPsiStr}psi)');
                out.add('시작 시간 : $startDtStr');
                out.add('검사 시간 : ${durStr}분');
              }

              return out.join(String.fromCharCode(10));
            }

            String _buildEndReportText() {
              final out = <String>[
                'DLT Leak Test (${_testTypeCtrl.text.trim()})',
                '',
                '           -종료 보고-',
                '',
                '공정명 : ${_processCtrl.text.trim()}',
                '',
                '위    치 : ${_locationCtrl.text.trim()}',
                '',
                'DLT-${_dltNoCtrl.text.trim()}',
              ];

              for (var entry in _testEntries) {
                double startPsiVal = double.parse(ReportUtils.truncate2(ReportUtils.parseDouble(entry.startPsiCtrl.text)));
                double startKgfVal = double.parse(ReportUtils.psiToKgf(startPsiVal));

                double endPsiVal = double.parse(ReportUtils.truncate2(ReportUtils.parseDouble(entry.endPsiCtrl.text)));
                double endKgfVal = double.parse(ReportUtils.psiToKgf(endPsiVal));

                double diffPsi = double.parse((endPsiVal - startPsiVal).toStringAsFixed(4));
                double diffKgf = double.parse((endKgfVal - startKgfVal).toStringAsFixed(4));

                String diffPsiSign = diffPsi >= 0 ? '+' : '-';
                String diffPsiStr = '$diffPsiSign${ReportUtils.truncate2(diffPsi.abs())}';

                String diffKgfSign = diffKgf < 0 ? '-' : '';
                String diffKgfStr = '$diffKgfSign${ReportUtils.truncate2(diffKgf.abs())}';

                DateTime startDt = entry.getStartDateTime();
                int durMin = int.tryParse(entry.durationMinCtrl.text.trim()) ?? 0;
                DateTime endDt = startDt.add(Duration(minutes: durMin));

                out.add('');
                out.add('라 \u2006인 \u2006명 \u2006: ${entry.lineNameCtrl.text.trim()} (${entry.result})');
                out.add('시작 압력 : ${startKgfVal.toStringAsFixed(2)}kgf/cm2 (${startPsiVal.toStringAsFixed(2)}psi)');
                out.add('종료 압력 : ${endKgfVal.toStringAsFixed(2)}kgf/cm2 (${endPsiVal.toStringAsFixed(2)}psi)');
                out.add('압력 변화 : ${diffKgfStr}kgf/cm2 (${diffPsiStr}psi)');
                out.add('시작 시간 : ${ReportUtils.formatKoreanDateTime(startDt)}');
                out.add('종료 시간 : ${ReportUtils.formatKoreanDateTime(endDt)}');
                out.add('검사 시간 : ${durMin}분');
              }

              return out.join(String.fromCharCode(10));
            }

            String _buildLogReportText() {
              final nl = String.fromCharCode(10);
              final out = <String>[
                'DLT번호 : ${_dltNoCtrl.text.trim()}',
                '',
                '위치 : ${_locationCtrl.text.trim()}',
              ];

              for (var entry in _logEntries) {
                out.add('');
                out.add('시간 / 압력 / PT${entry.ptNoCtrl.text.trim()}');
                out.add('');
                out.add('라인명 : ${entry.lineNameCtrl.text.trim()}');
                out.add('');

                double? prevPressure;
                for (var row in entry.pressureLogs) {
                  String t = row.timeCtrl.text.trim();
                  String pRaw = row.pressureCtrl.text.trim();
                  String note = row.noteCtrl.text.trim();
                  if (t.isEmpty && pRaw.isEmpty) continue;

                  double? currentP = double.tryParse(pRaw);
                  String pFormatted = currentP != null ? ReportUtils.truncate2(currentP) : pRaw;
                  double? truncatedP = currentP != null ? double.parse(pFormatted) : null;

                  String diffSuffix = '';
                  if (prevPressure != null && truncatedP != null) {
                    double diff = double.parse((truncatedP - prevPressure).toStringAsFixed(4));
                    if (diff != 0.0) {
                      String sign = diff > 0 ? '+' : '-';
                      diffSuffix = ' ($sign${ReportUtils.truncate2(diff.abs())})';
                    }
                  }
                  if (truncatedP != null) {
                    prevPressure = truncatedP;
                  }

                  String line = '$t $pFormatted$diffSuffix';
                  if (note.isNotEmpty) {
                    line += ' $note';
                  }
                  out.add(line);
                }

                out.add('');
                out.add('COMMENT');
                out.add(entry.commentCtrl.text.trim());
              }

              out.add('');
              out.add('시간 / 외부온도');
              out.add('');

              for (var row in _tempLogs) {
                String t = row.timeCtrl.text.trim();
                String temp = row.tempCtrl.text.trim().replaceAll('°C', '');
                if (t.isEmpty && temp.isEmpty) continue;
                out.add('$t ${temp}°C');
              }

              return out.join(nl);
            }

            void _parsePriorLogText() {
              final text = _priorLogPasteCtrl.text.trim();
              if (text.isEmpty) return;

              final lines = text.split(RegExp(r'\r?\n')).map((e) => e.trim()).toList();
              List<LogLineEntry> parsedEntries = [];
              LogLineEntry? currentEntry;
              List<String> currentCommentLines = [];

              List<TempLogRow> loadedTemp = [];
              bool inTempSection = false;
              bool inCommentSection = false;

              void flushCurrentComment() {
                if (currentEntry != null && currentCommentLines.isNotEmpty) {
                  currentEntry!.commentCtrl.text = currentCommentLines.join(String.fromCharCode(10));
                }
                currentCommentLines = [];
              }

              for (String line in lines) {
                if (line.isEmpty) continue;

                if (line.startsWith('DLT번호')) {
                  _dltNoCtrl.text = line.split(':').last.trim();
                } else if (line.startsWith('위치')) {
                  _locationCtrl.text = line.split(':').last.trim();
                } else if (line.contains('시간 / 압력 / PT')) {
                  flushCurrentComment();
                  inCommentSection = false;
                  inTempSection = false;
                  final m = RegExp(r'PT(\w*)').firstMatch(line);
                  final ptStr = m != null ? (m.group(1) ?? '') : '';
                  currentEntry = LogLineEntry(ptNo: ptStr, lineName: '', logs: [], comment: '');
                  _attachLogEntryListeners(currentEntry);
                  parsedEntries.add(currentEntry);
                } else if (line.startsWith('라인명')) {
                  final parsedLine = line.split(':').last.trim();
                  if (currentEntry == null) {
                    currentEntry = LogLineEntry(ptNo: '', lineName: parsedLine, logs: [], comment: '');
                    _attachLogEntryListeners(currentEntry);
                    parsedEntries.add(currentEntry);
                  } else {
                    currentEntry.lineNameCtrl.text = parsedLine;
                  }
                  _addNewLineName(parsedLine, selectImmediately: true);
                } else if (line == 'COMMENT') {
                  inCommentSection = true;
                  inTempSection = false;
                  currentCommentLines = [];
                } else if (line.startsWith('시간 / 외부온도')) {
                  flushCurrentComment();
                  inTempSection = true;
                  inCommentSection = false;
                } else if (inCommentSection) {
                  currentCommentLines.add(line);
                } else if (inTempSection) {
                  final m = RegExp(r'^(\d{1,2}:\d{2})\s+([0-9.-]+)').firstMatch(line);
                  if (m != null) {
                    loadedTemp.add(TempLogRow(time: m.group(1)!, temp: m.group(2)!));
                  }
                } else {
                  final m = RegExp(r'^(\d{1,2}:\d{2})\s+([0-9.]+)(?:\s*\([+-]?[0-9.]+\))?(?:\s+(.*))?$')
                      .firstMatch(line);
                  if (m != null && currentEntry != null) {
                    currentEntry.pressureLogs.add(PressureLogRow(
                      time: m.group(1)!,
                      pressure: m.group(2)!,
                      note: m.group(3)?.trim() ?? '',
                    ));
                  }
                }
              }
              flushCurrentComment();

              setState(() {
                if (parsedEntries.isNotEmpty) {
                  for (var e in _logEntries) {
                    e.dispose();
                  }
                  for (var entry in parsedEntries) {
                    if (entry.pressureLogs.isNotEmpty) {
                      String nextTime = _addMinutesToTimeStr(entry.pressureLogs.last.timeCtrl.text, 5);
                      entry.pressureLogs.add(PressureLogRow(time: nextTime, pressure: ''));
                    } else {
                      entry.pressureLogs.add(PressureLogRow(time: '', pressure: ''));
                    }
                  }
                  _logEntries = parsedEntries;
                  _activeLogEntryIndex = 0;
                }
                if (loadedTemp.isNotEmpty) {
                  for (var tr in _tempLogs) {
                    tr.dispose();
                  }
                  _tempLogs = loadedTemp;
                }
              });

              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text('사전보고 불러오기 완료 (${parsedEntries.length}개 라인)! 다음 시간 압력을 입력하세요.')),
              );
            }

            String _addMinutesToTimeStr(String hhmm, int addMin) {
              final parts = hhmm.split(':');
              if (parts.length != 2) return '';
              int h = int.tryParse(parts[0]) ?? 0;
              int m = int.tryParse(parts[1]) ?? 0;
              final dt = DateTime(2026, 1, 1, h, m).add(Duration(minutes: addMin));
              return '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
            }

            Future<void> _saveAndCopyReport(String reportType, String content) async {
              await Clipboard.setData(ClipboardData(text: content));

              String datePrefix = DateFormat('yyMMdd_HHmm').format(DateTime.now());
              String dlt = _dltNoCtrl.text.trim().isEmpty ? '000' : _dltNoCtrl.text.trim();
              String fileName = '${datePrefix}_DLT${dlt}_$reportType.txt';

              String saveMsg = '클립보드 복사 완료!';
              try {
                final dir = Directory(_saveFolderPath);
                if (!await dir.exists()) {
                  await dir.create(recursive: true);
                }
                final file = File('${dir.path}/$fileName');
                await file.writeAsString(content);
                saveMsg = '저장 및 클립보드 복사 완료! (위치: ${dir.path}/$fileName)';
              } catch (e) {
                saveMsg = '클립보드 복사 완료! (폴더 저장 시 앱 설정에서 파일 접근 권한을 허용해 주세요)';
              }

              if (!mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(saveMsg),
                  duration: const Duration(seconds: 3),
                  backgroundColor: const Color(0xFF1E3A8A),
                ),
              );
            }

            @override
            Widget build(BuildContext context) {
              return Scaffold(
                appBar: AppBar(
                  title: const Text('DLT 현장 카톡 보고서', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                  backgroundColor: const Color(0xFF1E3A8A),
                  foregroundColor: Colors.white,
                  actions: [
                    IconButton(
                      icon: const Icon(Icons.assignment_add),
                      tooltip: '작업일보 등록',
                      onPressed: _openDailyReportDialog,
                    ),
                    IconButton(
                      icon: const Icon(Icons.folder_open, color: Colors.lightGreenAccent),
                      tooltip: '저장 폴더 설정',
                      onPressed: _openFolderConfigDialog,
                    ),
                    IconButton(
                      icon: const Icon(Icons.refresh, color: Colors.amberAccent),
                      tooltip: '입력 변수 초기화',
                      onPressed: _showResetConfirmDialog,
                    ),
                  ],
                  bottom: TabBar(
                    controller: _tabController,
                    labelColor: Colors.amberAccent,
                    unselectedLabelColor: Colors.white70,
                    indicatorColor: Colors.amberAccent,
                    tabs: const [
                      Tab(text: '1.작업보고'),
                      Tab(text: '2.시작보고'),
                      Tab(text: '3.종료보고'),
                      Tab(text: '4.로그보고'),
                    ],
                  ),
                ),
                body: Column(
                  children: [
                    _buildCommonHeaderPanel(),
                    Expanded(
                      child: TabBarView(
                        controller: _tabController,
                        children: [
                          _buildWorkReportTab(),
                          _buildStartReportTab(),
                          _buildEndReportTab(),
                          _buildLogReportTab(),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            }

            Widget _buildLineSelectorBar() {
              final candidates = _getAvailableLineCandidates();

              return SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    const Padding(
                      padding: EdgeInsets.only(right: 6),
                      child: Text(
                        '라인 선택:',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF1E3A8A)),
                      ),
                    ),
                    ...candidates.map((lineName) {
                      final isSelected = _summaryLineCtrl.text.trim() == lineName;
                      return Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: InputChip(
                          label: Text(
                            lineName,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                              color: isSelected ? Colors.white : Colors.black87,
                            ),
                          ),
                          selected: isSelected,
                          selectedColor: const Color(0xFF1E3A8A),
                          backgroundColor: Colors.white,
                          checkmarkColor: Colors.white,
                          deleteIcon: Icon(
                            Icons.close,
                            size: 15,
                            color: isSelected ? Colors.white70 : Colors.grey.shade600,
                          ),
                          onDeleted: () => _removeLineName(lineName),
                          visualDensity: VisualDensity.compact,
                          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          onSelected: (selected) {
                            setState(() {
                              _applySelectedLineToActiveTarget(lineName);
                            });
                          },
                        ),
                      );
                    }),
                    ActionChip(
                      avatar: const Icon(Icons.add, size: 16, color: Color(0xFF1E3A8A)),
                      label: const Text(
                        '라인 추가',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF1E3A8A)),
                      ),
                      backgroundColor: Colors.blue.shade50,
                      side: const BorderSide(color: Color(0xFF1E3A8A), width: 0.8),
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      onPressed: _showAddLineDialog,
                    ),
                  ],
                ),
              );
            }

            Widget _buildCommonHeaderPanel() {
              return Container(
                color: Colors.blueGrey.shade50,
                padding: const EdgeInsets.all(10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          flex: 3,
                          child: TextField(
                            controller: _managerSearchCtrl,
                            onChanged: _applyManagerFilter,
                            decoration: InputDecoration(
                              labelText: '보고담당자 이름 입력 (자동연동)',
                              prefixIcon: const Icon(Icons.person_search, size: 20),
                              filled: true,
                              fillColor: Colors.white,
                              suffixIcon: IconButton(
                                icon: const Icon(Icons.edit_note),
                                onPressed: _openDailyReportDialog,
                                tooltip: '작업일보 입력/수정',
                              ),
                            ),
                          ),
                        ),
                        if (_matchedItems.length > 1) ...[
                          const SizedBox(width: 8),
                          DropdownButton<int>(
                            value: _selectedMatchIndex,
                            items: List.generate(
                              _matchedItems.length,
                              (idx) => DropdownMenuItem(
                                value: idx,
                                child: Text('DLT-${_matchedItems[idx].dltNo}'),
                              ),
                            ),
                            onChanged: (val) {
                              if (val != null) {
                                setState(() => _selectedMatchIndex = val);
                                _bindWorkItemToFields(_matchedItems[val]);
                              }
                            },
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(child: _miniField('업체명', _companyCtrl)),
                        const SizedBox(width: 6),
                        Expanded(child: _miniField('DLT번호', _dltNoCtrl)),
                        const SizedBox(width: 6),
                        Expanded(child: _miniField('공정명', _processCtrl)),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(flex: 2, child: _miniField('위치', _locationCtrl)),
                        const SizedBox(width: 6),
                        Expanded(
                          flex: 2,
                          child: TextField(
                            controller: _summaryLineCtrl,
                            style: const TextStyle(fontSize: 13),
                            onChanged: (val) {
                              if (_testEntries.isNotEmpty) {
                                int targetIdx = _activeTestEntryIndex.clamp(0, _testEntries.length - 1);
                                _testEntries[targetIdx].lineNameCtrl.text = val;
                              }
                              if (_logEntries.isNotEmpty) {
                                int logIdx = _activeLogEntryIndex.clamp(0, _logEntries.length - 1);
                                _logEntries[logIdx].lineNameCtrl.text = val;
                              }
                            },
                            decoration: const InputDecoration(
                              labelText: '기준 라인명(선택반영)',
                              filled: true,
                              fillColor: Colors.white,
                              contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    _buildLineSelectorBar(),
                  ],
                ),
              );
            }

            Widget _miniField(String label, TextEditingController ctrl) {
              return TextField(
                controller: ctrl,
                style: const TextStyle(fontSize: 13),
                decoration: InputDecoration(
                  labelText: label,
                  filled: true,
                  fillColor: Colors.white,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                ),
              );
            }

            Widget _buildWorkReportTab() {
              final preview = _buildWorkReportText();
              return SingleChildScrollView(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('상세 라인명 (작업보고용 / 선택칩 연동)', style: TextStyle(fontWeight: FontWeight.bold)),
                        TextButton.icon(
                          onPressed: () {
                            setState(() {
                              final c = TextEditingController();
                              c.addListener(() {
                                if (mounted) setState(() {});
                              });
                              _workDetailLineCtrls.add(c);
                            });
                          },
                          icon: const Icon(Icons.add, size: 18),
                          label: const Text('라인 추가'),
                        ),
                      ],
                    ),
                    ...List.generate(_workDetailLineCtrls.length, (i) {
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _workDetailLineCtrls[i],
                                onChanged: (_) => setState(() {}),
                                decoration: InputDecoration(labelText: '라인 ${i + 1}'),
                              ),
                            ),
                            if (_workDetailLineCtrls.length > 1)
                              IconButton(
                                icon: const Icon(Icons.remove_circle_outline, color: Colors.red),
                                onPressed: () {
                                  setState(() {
                                    final removedText = _workDetailLineCtrls[i].text.trim();
                                    _workDetailLineCtrls[i].dispose();
                                    _workDetailLineCtrls.removeAt(i);
                                    if (_summaryLineCtrl.text.trim() == removedText) {
                                      final remaining = _getAvailableLineCandidates();
                                      _summaryLineCtrl.text = remaining.isNotEmpty ? remaining.first : '';
                                    }
                                  });
                                },
                              ),
                          ],
                        ),
                      );
                    }),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _workContentCtrl,
                      maxLines: 3,
                      decoration: const InputDecoration(labelText: '작업내용 (직접 입력)'),
                    ),
                    const SizedBox(height: 16),
                    _buildPreviewAndCopyCard('작업보고', preview),
                  ],
                ),
              );
            }

            Widget _buildStartReportTab() {
              final preview = _buildStartReportText();

              return SingleChildScrollView(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      controller: _testTypeCtrl,
                      decoration: const InputDecoration(labelText: '테스트 구분 (예: 자체 1차 Test)'),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          '테스트 라인별 시작 정보 (${_testEntries.length}개 라인)',
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Color(0xFF1E3A8A)),
                        ),
                        ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.blue.shade50,
                            foregroundColor: const Color(0xFF1E3A8A),
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                          ),
                          onPressed: () => _addTestEntry(),
                          icon: const Icon(Icons.add_circle_outline, size: 18),
                          label: const Text('테스트 라인 추가', style: TextStyle(fontWeight: FontWeight.bold)),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    ...List.generate(_testEntries.length, (i) {
                      final entry = _testEntries[i];
                      final isActive = _activeTestEntryIndex == i;
                      double psiVal = ReportUtils.parseDouble(entry.startPsiCtrl.text);
                      String kgfConverted = ReportUtils.psiToKgf(ReportUtils.parseDouble(ReportUtils.truncate2(psiVal)));

                      return GestureDetector(
                        onTap: () => setState(() => _activeTestEntryIndex = i),
                        child: Container(
                          margin: const EdgeInsets.only(bottom: 12),
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: isActive ? Colors.blue.shade50.withOpacity(0.5) : Colors.white,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: isActive ? const Color(0xFF1E3A8A) : Colors.grey.shade300,
                              width: isActive ? 1.5 : 1.0,
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    '테스트 라인 #${i + 1} ${isActive ? "(상단 칩 선택 대상)" : ""}',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.bold,
                                      color: isActive ? const Color(0xFF1E3A8A) : Colors.grey.shade700,
                                    ),
                                  ),
                                  if (_testEntries.length > 1)
                                    InkWell(
                                      onTap: () => _removeTestEntry(i),
                                      child: const Padding(
                                        padding: EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                                        child: Row(
                                          children: [
                                            Icon(Icons.delete_outline, size: 16, color: Colors.red),
                                            Text('삭제', style: TextStyle(fontSize: 12, color: Colors.red)),
                                          ],
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              TextField(
                                controller: entry.lineNameCtrl,
                                onTap: () => setState(() => _activeTestEntryIndex = i),
                                decoration: const InputDecoration(
                                  labelText: '라 인 명',
                                  filled: true,
                                  fillColor: Colors.white,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Row(
                                children: [
                                  Expanded(
                                    flex: 3,
                                    child: TextField(
                                      controller: entry.startPsiCtrl,
                                      onTap: () => setState(() => _activeTestEntryIndex = i),
                                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                      decoration: const InputDecoration(
                                        labelText: '시작 압력 (psi)',
                                        suffixText: 'psi',
                                        filled: true,
                                        fillColor: Colors.white,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    flex: 2,
                                    child: Container(
                                      padding: const EdgeInsets.all(10),
                                      decoration: BoxDecoration(
                                        color: Colors.grey.shade200,
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: Text(
                                        '변환: ${kgfConverted}kgf/cm2',
                                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Row(
                                children: [
                                  Expanded(
                                    flex: 3,
                                    child: OutlinedButton.icon(
                                      style: OutlinedButton.styleFrom(backgroundColor: Colors.white),
                                      icon: const Icon(Icons.calendar_today, size: 15),
                                      label: Text(
                                        DateFormat('yy년 MM월 dd일').format(entry.startDate),
                                        style: const TextStyle(fontSize: 12),
                                      ),
                                      onPressed: () async {
                                        setState(() => _activeTestEntryIndex = i);
                                        final picked = await showDatePicker(
                                          context: context,
                                          initialDate: entry.startDate,
                                          firstDate: DateTime(2024),
                                          lastDate: DateTime(2030),
                                        );
                                        if (picked != null) setState(() => entry.startDate = picked);
                                      },
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    flex: 2,
                                    child: TextField(
                                      controller: entry.startHourCtrl,
                                      onTap: () => setState(() => _activeTestEntryIndex = i),
                                      keyboardType: TextInputType.number,
                                      decoration: const InputDecoration(
                                        labelText: '시(HH)',
                                        filled: true,
                                        fillColor: Colors.white,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    flex: 2,
                                    child: TextField(
                                      controller: entry.startMinCtrl,
                                      onTap: () => setState(() => _activeTestEntryIndex = i),
                                      keyboardType: TextInputType.number,
                                      decoration: const InputDecoration(
                                        labelText: '분(mm)',
                                        filled: true,
                                        fillColor: Colors.white,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              TextField(
                                controller: entry.durationMinCtrl,
                                onTap: () => setState(() => _activeTestEntryIndex = i),
                                keyboardType: TextInputType.number,
                                decoration: const InputDecoration(
                                  labelText: '검사 시간 (분 단위 수동입력)',
                                  suffixText: '분',
                                  filled: true,
                                  fillColor: Colors.white,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    }),
                    const SizedBox(height: 8),
                    _buildPreviewAndCopyCard('시작보고', preview),
                  ],
                ),
              );
            }

            Widget _buildEndReportTab() {
              final preview = _buildEndReportText();

              return SingleChildScrollView(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            '※ 시작보고의 ${_testEntries.length}개 라인(시작압력/시간/검사시간)과 자동 연동됩니다.',
                            style: const TextStyle(fontSize: 12, color: Colors.blueGrey),
                          ),
                        ),
                        TextButton.icon(
                          onPressed: () => _addTestEntry(),
                          icon: const Icon(Icons.add, size: 18),
                          label: const Text('라인 추가'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    ...List.generate(_testEntries.length, (i) {
                      final entry = _testEntries[i];
                      final isActive = _activeTestEntryIndex == i;
                      double endPsiVal = ReportUtils.parseDouble(entry.endPsiCtrl.text);
                      String endKgfConverted = ReportUtils.psiToKgf(ReportUtils.parseDouble(ReportUtils.truncate2(endPsiVal)));

                      return GestureDetector(
                        onTap: () => setState(() => _activeTestEntryIndex = i),
                        child: Container(
                          margin: const EdgeInsets.only(bottom: 12),
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: isActive ? Colors.blue.shade50.withOpacity(0.5) : Colors.white,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: isActive ? const Color(0xFF1E3A8A) : Colors.grey.shade300,
                              width: isActive ? 1.5 : 1.0,
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    '종료 라인 #${i + 1} : ${entry.lineNameCtrl.text.trim()}',
                                    style: const TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.bold,
                                      color: Color(0xFF1E3A8A),
                                    ),
                                  ),
                                  if (_testEntries.length > 1)
                                    InkWell(
                                      onTap: () => _removeTestEntry(i),
                                      child: const Text('삭제', style: TextStyle(fontSize: 12, color: Colors.red)),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '시작: ${ReportUtils.truncate2(ReportUtils.parseDouble(entry.startPsiCtrl.text))}psi  |  ${entry.startHourCtrl.text}:${entry.startMinCtrl.text.padLeft(2, '0')} (${entry.durationMinCtrl.text}분)',
                                style: TextStyle(fontSize: 11, color: Colors.grey.shade700),
                              ),
                              const SizedBox(height: 8),
                              Row(
                                children: [
                                  Expanded(
                                    flex: 3,
                                    child: TextField(
                                      controller: entry.endPsiCtrl,
                                      onTap: () => setState(() => _activeTestEntryIndex = i),
                                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                      decoration: const InputDecoration(
                                        labelText: '종료 압력 (psi 수동입력)',
                                        suffixText: 'psi',
                                        filled: true,
                                        fillColor: Colors.white,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    flex: 2,
                                    child: Container(
                                      padding: const EdgeInsets.all(10),
                                      decoration: BoxDecoration(
                                        color: Colors.grey.shade200,
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: Text(
                                        '변환: ${endKgfConverted}kgf/cm2',
                                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Row(
                                children: [
                                  const Text('판정 결과:  ', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
                                  ChoiceChip(
                                    label: const Text('PASS'),
                                    selected: entry.result == 'PASS',
                                    visualDensity: VisualDensity.compact,
                                    onSelected: (_) => setState(() => entry.result = 'PASS'),
                                  ),
                                  const SizedBox(width: 8),
                                  ChoiceChip(
                                    label: const Text('FAIL'),
                                    selected: entry.result == 'FAIL',
                                    visualDensity: VisualDensity.compact,
                                    onSelected: (_) => setState(() => entry.result = 'FAIL'),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      );
                    }),
                    const SizedBox(height: 8),
                    _buildPreviewAndCopyCard('종료보고', preview),
                  ],
                ),
              );
            }

            Widget _buildLogReportTab() {
              final preview = _buildLogReportText();
              return SingleChildScrollView(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ExpansionTile(
                      title: const Text('사전보고 텍스트 이어쓰기 (클릭)', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold)),
                      tilePadding: EdgeInsets.zero,
                      children: [
                        TextField(
                          controller: _priorLogPasteCtrl,
                          maxLines: 5,
                          decoration: const InputDecoration(
                            hintText: '이전 카톡 로그보고 내용을 붙여넣고 [불러오기]를 누르세요.',
                          ),
                        ),
                        const SizedBox(height: 6),
                        Align(
                          alignment: Alignment.centerRight,
                          child: ElevatedButton.icon(
                            onPressed: _parsePriorLogText,
                            icon: const Icon(Icons.input, size: 18),
                            label: const Text('불러오기 및 다음 시간 생성'),
                          ),
                        ),
                      ],
                    ),
                    const Divider(),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          '라인별 압력 및 코멘트 (${_logEntries.length}개 라인)',
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Color(0xFF1E3A8A)),
                        ),
                        ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.blue.shade50,
                            foregroundColor: const Color(0xFF1E3A8A),
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                          ),
                          onPressed: () => _addLogEntry(),
                          icon: const Icon(Icons.add_circle_outline, size: 18),
                          label: const Text('로그 라인 추가', style: TextStyle(fontWeight: FontWeight.bold)),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    ...List.generate(_logEntries.length, (entryIdx) {
                      final entry = _logEntries[entryIdx];
                      final isActive = _activeLogEntryIndex == entryIdx;

                      return GestureDetector(
                        onTap: () => setState(() => _activeLogEntryIndex = entryIdx),
                        child: Container(
                          margin: const EdgeInsets.only(bottom: 12),
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: isActive ? Colors.blue.shade50.withOpacity(0.5) : Colors.white,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: isActive ? const Color(0xFF1E3A8A) : Colors.grey.shade300,
                              width: isActive ? 1.5 : 1.0,
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    '로그 블록 #${entryIdx + 1} ${isActive ? "(상단 칩 선택 대상)" : ""}',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.bold,
                                      color: isActive ? const Color(0xFF1E3A8A) : Colors.grey.shade700,
                                    ),
                                  ),
                                  if (_logEntries.length > 1)
                                    InkWell(
                                      onTap: () => _removeLogEntry(entryIdx),
                                      child: const Padding(
                                        padding: EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                                        child: Row(
                                          children: [
                                            Icon(Icons.delete_outline, size: 16, color: Colors.red),
                                            Text('삭제', style: TextStyle(fontSize: 12, color: Colors.red)),
                                          ],
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Row(
                                children: [
                                  SizedBox(
                                    width: 95,
                                    child: TextField(
                                      controller: entry.ptNoCtrl,
                                      onTap: () => setState(() => _activeLogEntryIndex = entryIdx),
                                      decoration: const InputDecoration(
                                        labelText: 'PT 번호',
                                        filled: true,
                                        fillColor: Colors.white,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: TextField(
                                      controller: entry.lineNameCtrl,
                                      onTap: () => setState(() => _activeLogEntryIndex = entryIdx),
                                      decoration: const InputDecoration(
                                        labelText: '라인명',
                                        filled: true,
                                        fillColor: Colors.white,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              ...List.generate(entry.pressureLogs.length, (i) {
                                final row = entry.pressureLogs[i];
                                return Padding(
                                  padding: const EdgeInsets.only(bottom: 6),
                                  child: Row(
                                    children: [
                                      SizedBox(
                                        width: 72,
                                        child: TextField(
                                          controller: row.timeCtrl,
                                          onTap: () => setState(() => _activeLogEntryIndex = entryIdx),
                                          onChanged: (_) => setState(() {}),
                                          decoration: const InputDecoration(
                                            labelText: '시간',
                                            filled: true,
                                            fillColor: Colors.white,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      Expanded(
                                        flex: 2,
                                        child: TextField(
                                          controller: row.pressureCtrl,
                                          onTap: () => setState(() => _activeLogEntryIndex = entryIdx),
                                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                          onChanged: (_) => setState(() {}),
                                          decoration: const InputDecoration(
                                            labelText: '압력(psi)',
                                            filled: true,
                                            fillColor: Colors.white,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      Expanded(
                                        flex: 2,
                                        child: TextField(
                                          controller: row.noteCtrl,
                                          onTap: () => setState(() => _activeLogEntryIndex = entryIdx),
                                          onChanged: (_) => setState(() {}),
                                          decoration: const InputDecoration(
                                            labelText: '비고',
                                            filled: true,
                                            fillColor: Colors.white,
                                          ),
                                        ),
                                      ),
                                      IconButton(
                                        icon: const Icon(Icons.remove_circle_outline, color: Colors.red, size: 20),
                                        onPressed: () {
                                          setState(() {
                                            entry.pressureLogs[i].dispose();
                                            entry.pressureLogs.removeAt(i);
                                          });
                                        },
                                      ),
                                    ],
                                  ),
                                );
                              }),
                              Align(
                                alignment: Alignment.centerRight,
                                child: TextButton.icon(
                                  onPressed: () {
                                    setState(() {
                                      _activeLogEntryIndex = entryIdx;
                                      String nextTime = entry.pressureLogs.isNotEmpty
                                          ? _addMinutesToTimeStr(entry.pressureLogs.last.timeCtrl.text, 5)
                                          : '13:00';
                                      entry.pressureLogs.add(PressureLogRow(time: nextTime));
                                    });
                                  },
                                  icon: const Icon(Icons.add, size: 18),
                                  label: const Text('압력 행 추가'),
                                ),
                              ),
                              const SizedBox(height: 4),
                              TextField(
                                controller: entry.commentCtrl,
                                onTap: () => setState(() => _activeLogEntryIndex = entryIdx),
                                maxLines: 2,
                                decoration: InputDecoration(
                                  labelText: 'COMMENT (블록 #${entryIdx + 1})',
                                  filled: true,
                                  fillColor: Colors.white,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    }),
                    const Divider(height: 20),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Colors.teal.shade50.withOpacity(0.6),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: Colors.teal.shade200),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Icon(Icons.thermostat, size: 18, color: Colors.teal),
                              const SizedBox(width: 4),
                              const Text(
                                '시간 / 외부온도 (기상청 KMA 자동연동)',
                                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Colors.teal),
                              ),
                              const Spacer(),
                              if (_isFetchingWeather)
                                const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(strokeWidth: 2),
                                ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(
                                child: DropdownButtonFormField<SiteLocationInfo>(
                                  value: _selectedSite,
                                  isExpanded: true,
                                  decoration: const InputDecoration(
                                    labelText: '현장 지역 선택',
                                    filled: true,
                                    fillColor: Colors.white,
                                    contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                  ),
                                  items: KmaWeatherService.presetSites
                                      .map(
                                        (site) => DropdownMenuItem(
                                          value: site,
                                          child: Text(site.name, style: const TextStyle(fontSize: 13)),
                                        ),
                                      )
                                      .toList(),
                                  onChanged: _onSiteChanged,
                                ),
                              ),
                              const SizedBox(width: 8),
                              ElevatedButton.icon(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: Colors.teal.shade700,
                                  foregroundColor: Colors.white,
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                                ),
                                onPressed: _isFetchingWeather ? null : () => _refreshAllTemperatures(showFeedback: true),
                                icon: const Icon(Icons.cloud_download, size: 16),
                                label: const Text('기온 일괄조회', style: TextStyle(fontSize: 12)),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          const Text(
                            '※ 시간을 수동 입력(예: 14:00, 14:30)하면 선택한 현장의 기상청 기온이 자동 입력됩니다.',
                            style: TextStyle(fontSize: 11, color: Colors.blueGrey),
                          ),
                          const SizedBox(height: 8),
                          ...List.generate(_tempLogs.length, (i) {
                            final row = _tempLogs[i];
                            return Padding(
                              padding: const EdgeInsets.only(bottom: 6),
                              child: Row(
                                children: [
                                  SizedBox(
                                    width: 90,
                                    child: TextField(
                                      controller: row.timeCtrl,
                                      onChanged: (val) {
                                        setState(() {});
                                        row.debounceTimer?.cancel();
                                        if (RegExp(r'^\d{1,2}:\d{2}$').hasMatch(val.trim())) {
                                          row.debounceTimer = Timer(
                                            const Duration(milliseconds: 500),
                                            () => _autoFillTemperatureForRow(row, showError: false),
                                          );
                                        }
                                      },
                                      decoration: const InputDecoration(
                                        labelText: '시간(HH:mm)',
                                        filled: true,
                                        fillColor: Colors.white,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: TextField(
                                      controller: row.tempCtrl,
                                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                      onChanged: (_) => setState(() {}),
                                      decoration: const InputDecoration(
                                        labelText: '외부온도 (자동/수동)',
                                        suffixText: '°C',
                                        filled: true,
                                        fillColor: Colors.white,
                                      ),
                                    ),
                                  ),
                                  IconButton(
                                    icon: const Icon(Icons.delete_outline, color: Colors.red, size: 20),
                                    onPressed: () {
                                      setState(() {
                                        _tempLogs[i].dispose();
                                        _tempLogs.removeAt(i);
                                      });
                                    },
                                  ),
                                ],
                              ),
                            );
                          }),
                          Align(
                            alignment: Alignment.centerRight,
                            child: TextButton.icon(
                              onPressed: () {
                                String nextTime = _tempLogs.isNotEmpty
                                    ? _addMinutesToTimeStr(_tempLogs.last.timeCtrl.text, 30)
                                    : DateFormat('HH:mm').format(DateTime.now());
                                final newRow = TempLogRow(time: nextTime);
                                setState(() {
                                  _tempLogs.add(newRow);
                                });
                                _autoFillTemperatureForRow(newRow, showError: true);
                              },
                              icon: const Icon(Icons.add),
                              label: const Text('온도 행 추가 (기온 자동생성)'),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    _buildPreviewAndCopyCard('로그데이터보고', preview),
                  ],
                ),
              );
            }

            Widget _buildPreviewAndCopyCard(String reportType, String content) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text('카카오톡 전송 미리보기 (원본 양식 고정)', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                  const SizedBox(height: 6),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFE812),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: Colors.amber.shade700),
                    ),
                    child: SelectableText(
                      content,
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 14,
                        color: Colors.black,
                        height: 1.35,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF1E3A8A),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                    onPressed: () => _saveAndCopyReport(reportType, content),
                    icon: const Icon(Icons.copy_all),
                    label: const Text(
                      '지정폴더 저장 및 클립보드 복사',
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                    ),
                  ),
                  const SizedBox(height: 24),
                ],
              );
            }
          }
          EOF

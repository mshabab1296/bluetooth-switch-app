import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_colorpicker/flutter_colorpicker.dart';
import 'package:flutter_bluetooth_serial/flutter_bluetooth_serial.dart';
import 'package:permission_handler/permission_handler.dart';

void main() {
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      home: const BluetoothPage(),
    );
  }
}

class BluetoothPage extends StatefulWidget {
  const BluetoothPage({super.key});

  @override
  State<BluetoothPage> createState() => _BluetoothPageState();
}

class MySwitch {
  final String name;
  final int index;
  var state = false;

  MySwitch({
    required this.name,
    required this.index,
  });
}

class _BluetoothPageState extends State<BluetoothPage> with SingleTickerProviderStateMixin {
  late AnimationController _rotationController;
  BluetoothDevice? hc05;
  BluetoothConnection? connection;
  bool isConnecting = false;
  bool isConnected = false;
  String receivedData = "";
  final TextEditingController messageController = TextEditingController();

  // Switches
  List<MySwitch> switches = [
    MySwitch(name: "Ceiling Lights", index: 4), 
    MySwitch(name: "Tube Light", index: 3),
    MySwitch(name: "Led Strips", index: 5),
    MySwitch(name: "Chandelier", index: 2),
    MySwitch(name: "Fan", index: 1),
  ];

  // Switch states
  // List<bool> switchStates = [false, false, false, false, false];

  // RGB values
  String selectedColorName = "";
  Color selectedColor = Colors.black;


  @override
  void initState() {
    super.initState();
    _rotationController = AnimationController(
      duration: const Duration(seconds: 2), // Adjust for desired spin speed
      vsync: this,
    )..repeat();
    setup();
  }

  Future<void> setup() async {
    bool ok = await askBluetoothPermissions();

    if (!ok) {
      print("Permissions not granted");
      return;
    }

    getBondedDevices();  // now safe to call
  }

  Future<bool> askBluetoothPermissions() async {
    Map<Permission, PermissionStatus> statuses = await [
      Permission.bluetooth,
      Permission.bluetoothScan,
      Permission.bluetoothConnect,
      Permission.location, // needed for Android <12
    ].request();

    bool granted = statuses.values.every((status) => status.isGranted);

    return granted;
  }

  /// Fetch paired devices & auto-select HC-05
  Future<void> getBondedDevices() async {
    final List<BluetoothDevice> devices =
        await FlutterBluetoothSerial.instance.getBondedDevices();

    setState(() {
      hc05 = devices.firstWhere(
        (d) => d.name == "HC-05" || d.name == "HC05",
        orElse: () => devices.isNotEmpty ? devices[0] : BluetoothDevice(address: ""),
      );
    });
    connect();
  }

  /// Connect to HC-05
  Future<void> connect() async {
    if (hc05 == null || hc05!.address.isEmpty) return;
    setState(() => isConnecting = true);

    try {
      connection = await BluetoothConnection.toAddress(hc05!.address);
      setState(() {
        isConnected = true;
        isConnecting = false;
      });

      // Listen for incoming messages
      connection!.input!.listen((Uint8List data) {
          final raw = String.fromCharCodes(data);

          // Split into individual message lines
          final lines = raw.split('\n');

          for (var line in lines) {
            final msg = line.trim();
            if (msg.isNotEmpty) {
              print("Received: $msg");
              parseIncomingMessage(msg);
            }
          }
      }).onDone(() {
        print("Disconnected by remote)");

        setState(() {
          isConnected = false;
        });
      });

      // Send "STATE" command to get the current state of the switchStates and RGB.
      sendMessage("STATE");
      
    } catch (e) {
      setState(() => isConnecting = false);
      debugPrint("Connection failed: $e");
    }
  }

  void parseIncomingMessage(String msg) {
    // Example messages:
    // SWITCH:3-ON, UPDATED-SWITCH:3-ON
    // RGB:255-152-0, UPDATED-RGB:255-152-0

    if (msg.startsWith("UPDATED-")) {
      msg = msg.replaceFirst("UPDATED-", "");
    }

    if (msg.startsWith("SWITCH:")) {
      final parts = msg.replaceFirst("SWITCH:", "").split("-");

      if (parts.length == 2) {
        int index = int.tryParse(parts[0]) ?? -1;
        String state = parts[1];

        if (index >= 1 && index <= switches.length) {
          var s = switches.firstWhere((s) => s.index == index);
          setState(() {
            s.state = (state == "ON");
          });

          print("Updated relay $index => ${s.state}");
        }
      }
    }

    else if (msg.startsWith("RGB:")) {
      final parts = msg.replaceFirst("RGB:", "").split("-");

      if (parts.length == 3) {
        int r = int.tryParse(parts[0]) ?? 0;
        int g = int.tryParse(parts[1]) ?? 0;
        int b = int.tryParse(parts[2]) ?? 0;

        setState(() {
          selectedColor = Color.fromRGBO(r, g, b, 1.0);
          selectedColorName = makeColorName(selectedColor);
        });

        print("Updated color => $selectedColorName");
      }
    }

    else {
      print("Unknown message: $msg");
    }
  }


  void disconnect() {
    try {
      connection?.finish(); // politely close the connection
    } catch (_) {
      connection?.dispose(); // force dispose if needed
    } finally {
      setState(() {
        connection = null;
        isConnected = false;
        isConnecting = false;
      });
    }
  }

  @override
  void dispose() {
    _rotationController.dispose();
    connection?.dispose();
    super.dispose();
  }

    /// Send message
  void sendMessage(String cmd) {
    if (connection != null && connection!.isConnected) {
      if (cmd != "") {
        print("Sending command: $cmd");
        final bytes = utf8.encode(cmd + '\n');
        // _connection!.output.add(Uint8List.fromList(bytes));
        connection!.output.add(Uint8List.fromList(bytes));
        messageController.clear();
      }
    }else {
      print("Not connected — cannot send");
    }
  }

  void _onRelayToggle(MySwitch s, bool value) {
    setState(() => s.state = value);
    print("Switch ${s.name} is-----: ${s.state} --- Index is ${s.index}");
    // build the command your Arduino expects, for example:
    final cmd = "SWITCH:${s.index}-${value ? "ON": "OFF"}";
    sendMessage(cmd); // async, sends over the open connection
  }

  void _onColorChanged() {
    if (selectedColor != null) {
      final red = selectedColor.red;
      final green = selectedColor.green;
      final blue = selectedColor.blue;
      final cmd = "RGB:${selectedColor.red..toInt()}-${green.toInt()}-${blue.toInt()}";
      sendMessage(cmd); // async, sends over the open connection
    }
  }

  void _onSyncClicked() {
    sendMessage("STATE");
  }

  String makeColorName(Color color) {
    final r = color.red;
    final g = color.green;
    final b = color.blue;
    return "($r, $g, $b)";
  }

  Widget _colorButton(String name, Color color) {
    bool isSelected = (selectedColorName == makeColorName(color));

    return GestureDetector(
      onTap: () {
        setState(() {
          selectedColor = color;
          selectedColorName = makeColorName(color);
          _onColorChanged();
        });
      },
      child: Container(
        // padding: const EdgeInsets.all(1),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isSelected ? Colors.black : Colors.grey,
            width: isSelected ? 2.5 : 1,
          ),
        ),
        child: Column(
          children: [
            Container(
              width: 40,
              height: 30,
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(8),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        // Left side title + small subtitle with device info
        backgroundColor: const Color.fromARGB(255, 97, 241, 225),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text("Smart Room"),
          ],
        ),

        // Connect / Disconnect button moved to the top right
        actions: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: IconButton(
              onPressed: isConnecting
                  ? null
                  : isConnected
                      ? disconnect
                      : connect,
              icon: isConnecting
                    ? RotationTransition(
                        turns: _rotationController,
                        child: const Icon(
                          Icons.sync,
                          size: 28,
                          color: Color.fromARGB(255, 0, 0, 0),
                        ),
                      )
                    : Icon(
                        isConnected
                            ? Icons.bluetooth_connected
                            : Icons.bluetooth_searching,
                        size: 28,
                        color: isConnected ? const Color.fromARGB(255, 61, 225, 1) : const Color.fromARGB(255, 181, 1, 1),
                      ),
              color: isConnected ? const Color.fromARGB(255, 61, 225, 1) : const Color.fromARGB(255, 181, 1, 1),
              iconSize: 28,
              tooltip: isConnected ? "Disconnect" : "Connect",
            ),
          ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(16.0),
                child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              "Switches",
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 5),

            // 5 Switch Buttons
            for (final sw in switches)
              Container(
                padding: EdgeInsets.symmetric(vertical: 1, horizontal: 12),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(sw.name, style: TextStyle(fontSize: 16)),
                    Transform.scale(
                      scale: 0.8, // make the switch smaller
                      child: Switch(
                        value: sw.state,
                        onChanged: (val) {
                          setState(() {
                            sw.state = val;
                          });
                          print("Switch ${sw.name} is ${val}");
                          _onRelayToggle(sw, val); 
                        },
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 20),


            // ---------- COLOR BUTTONS ----------
            const Text(
              "LED Strip Color",
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),

            Center(
              child: Container(
                width: 60,
                height: 60,
                decoration: BoxDecoration(
                  color: selectedColor,
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.black26, width: 2),
                ),
              ),
            ),
            SizedBox(height: 10),

            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                _colorButton("Red", Color.fromARGB(255, 255, 0, 0)),
                _colorButton("Green", Color.fromARGB(255, 0, 255, 0)),
                _colorButton("Blue", Color.fromARGB(255, 0, 0, 255)),
                _colorButton("Yellow", Colors.yellow),
                _colorButton("Orange", Colors.orange),
                _colorButton("Pink", Color.fromARGB(255, 255, 0, 127)),
                _colorButton("Purple", Colors.purple),
                _colorButton("Cyan", Colors.cyan),
                _colorButton("Teal", Colors.teal),
                _colorButton("Lime", Colors.lime),
                _colorButton("Warm White", Color.fromARGB(255, 255, 244, 229)),
                _colorButton("White", Colors.white),
              ],
            ),
            const SizedBox(height: 10),

            ElevatedButton(
              onPressed: () {
                showDialog(
                  context: context,
                  builder: (context) {
                    Color tempColor = selectedColor; // temporary color

                    return AlertDialog(
                      title: const Text("Pick a Color"),
                      content: SingleChildScrollView(
                        child: ColorPicker(
                          pickerColor: tempColor,
                          onColorChanged: (color) {
                            tempColor = color;
                          },
                          enableAlpha: false, // remove transparency slider
                          displayThumbColor: true,
                        ),
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(context),
                          child: const Text("Cancel"),
                        ),
                        ElevatedButton(
                          onPressed: () {
                            setState(() {
                              selectedColor = tempColor;
                            });
                            Navigator.pop(context);
                            _onColorChanged();
                          },
                          child: const Text("Select"),
                        )
                      ],
                    );
                  },
                );
              },
              child: const Text("Open Color Picker"),
            ),
            const SizedBox(height: 10),

            Center(
              child: IconButton(
                onPressed: () => _onSyncClicked(),
                icon: Icon(Icons.sync),
                iconSize: 28,
                tooltip: "Sync with device",
              ),
            ),
            SizedBox(height: 10),
          ],
        ),
      ),
    );
  }
}

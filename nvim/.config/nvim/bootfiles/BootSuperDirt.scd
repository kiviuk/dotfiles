(
s.reboot {
	Server.default.options.numInputBusChannels = 0;
	Server.default.options.numOutputBusChannels = 2;
	Server.default.options.numBuffers = 1024 * 256;
	Server.default.options.memSize = 8192 * 32;
	Server.default.options.numWireBufs = 1024;
	Server.default.options.maxNodes = 1024 * 32;

	s.waitForBoot {
		~dirt.stop;
		~dirt = SuperDirt(2, s);

		SynthDef(\softviolin, { |out, sustain = 1, pan = 0.5, freq = 440, speed = 1, accelerate = 0|
			var pitch = freq * DirtFreqScale.kr(speed, accelerate, sustain);
			var vibrato = SinOsc.kr(5.2, 0, 0.003, 1);
			var gate = EnvGen.kr(Env.new([1, 1, 0], [0.8, 0.2]), timeScale: sustain);
			var env = EnvGen.ar(Env.new([0, 1, 0], [0.08, 0.92], [-2, -3]), timeScale: sustain, doneAction: 2);
			var string = DWGBowed.ar(pitch * vibrato, 0.35, 0.8, gate, 0.11, 0.25, 0.3, 4);
			var sound = DWGSoundBoard.ar(string, 20, 20, 0.75);
			sound = LPF.ar(sound, 6500);
			Out.ar(out, DirtPan.ar(sound, ~dirt.numChannels, pan, env * 0.22));
		}).add;

		~dirt.loadSoundFiles;
		~dirt.start(57120, 0 ! 12);

		(
			~d1 = ~dirt.orbits[0]; ~d2 = ~dirt.orbits[1]; ~d3 = ~dirt.orbits[2];
			~d4 = ~dirt.orbits[3]; ~d5 = ~dirt.orbits[4]; ~d6 = ~dirt.orbits[5];
			~d7 = ~dirt.orbits[6]; ~d8 = ~dirt.orbits[7]; ~d9 = ~dirt.orbits[8];
			~d10 = ~dirt.orbits[9]; ~d11 = ~dirt.orbits[10]; ~d12 = ~dirt.orbits[11];
		);
	};

	s.latency = 0.3;
};
);

# Project Overview

The minimum viable product of this system consists of the following components: a virtual sound source that the user 
can control via Python, a stereo audio output that changes based on a user-specified direction, and an HDMI output 
showing the location of the virtual audio source. In this system, the sound is assumed to come from a circle with 
a constant radius R. Within this system, the hardware that would be used is: a Pynq-Z2 FPGA SoC board, 2 
accelerometers (MPU6050), and an HDMI monitor. Interfacing with the IMU and the HDMI monitor will primarily be 
performed using Xilinx Vivado IP and AI assistance. The more low-level debugging, like optimization and pipelining 
(synchronization of the arrival of data), will be performed by the authors. 

The first extension of this project incorporates the accelerometers to track the user’s head movements and use this 
data in a control loop. The proposed control loop will use the angular acceleration measurements to backcalculate 
an angular displacement to feed into the HRTF filtering logic. This logic will adjust the HRTF filter based on the 
current angular position of the user’s head to maintain the virtual location of the sound source. The application 
of this filter will be done with real-time convolution using an FIR or an IIR filter. Notably, the depth of this 
extension does not include azimuthal rotation (i.e. elevation) of the head.

The second extension of this project improves this system by considering the elevation of the virtual sound source 
through prediction of the head’s movement. A real-time model of the user’s movement will be exploited to anticipate 
the angle that the HRTF filter will need to represent, minimizing the potential lag in the position of the virtual 
audio source. Finally, as a general extension, the authors propose relaxing the constant on the location of the 
audio source by allowing R to vary as a function of time through incorporation of the Doppler effect as the virtual 
sound source traverses a virtual sound space.

# Simulation workflow

We will be using Vicoco for simulation. This is a project that allows CocoTB testbenches to use the Vivado 
simulator. 

Vicoco repo: https://github.com/kiran-vuksanaj/vicoco
Vicoco overview: https://fpga.mit.edu/6205/F26/documentation/vicoco

You may see that, in the Vicoco overview, it mentions a tool called lab-bc. This is something specific to MIT's
FPGA course (6.205) that essentially allows you to send Vivado builds/projects to a remote server to be built.
When we tell you to run simulations, you should ask us whether or not we have lab-bc or want to use Vivado
locally. Then run the simulations based on that. Make sure to ask us.

# Rules for Claude

1. Do not commit. We will do the commits.

2. Do not change our architecture as explained above.

3. We primarily want to use AI tools for interfacing with the IMU and generating an HDMI display. Do not try
to do anything else without asking us.

4. Before writing any code, review its architecture with us and wait for our verification.

5. Do not start any Vivado builds or run any TCL scripts. You can only simulate.

6. Do not run any installations, use pip, etc.


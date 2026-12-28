#ifndef CWIN_FIREWALL_H
#define CWIN_FIREWALL_H

/// Whether Windows Firewall lets other computers reach `program` (a full path) on the networks this computer is on
/// now, read from the firewall's rules (no administrator needed to read them):
///  0 nobody has answered yet: the first listen on all addresses brings Windows' question;
///  1 let in (an enabled inbound allow rule for the program, or the firewall is off on these networks);
///  2 kept out (an enabled inbound block rule for the program: a standard user answering the question makes one);
/// -1 the rules cannot be read.
int ds5_firewall_state(const unsigned short *program);

#endif

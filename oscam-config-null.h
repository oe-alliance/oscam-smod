#ifndef OSCAM_CONFIG_NULL_H_
#define OSCAM_CONFIG_NULL_H_

FILE *conf_file(const char *filename);

#ifdef CARDREADER_PCSC
char *pcsc_reader_names(void); // csctapi/ifd_pcsc.c
#endif

#endif

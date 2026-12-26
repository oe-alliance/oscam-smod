#define MODULE_LOG_PREFIX "zeroconf"

#include "globals.h"
#include <dirent.h>
#include "oscam-string.h"
#include "oscam-config-null.h"

/* Without an oscam.user or oscam.server, a default one is used: the user "dvbapi"
   and one reader for every card reader that is found. Nothing is saved. */

#define SERIAL_DIR "/dev/serial/by-id"
#define READER_DEFAULTS "group = 1\nemmcache = 1,3,2\n\n"

static int32_t add_internal(FILE *f, const char *name)
{
	int32_t count = 0;
	char path[32];
	snprintf(path, sizeof(path), "/dev/%s", name);
	if(!access(path, F_OK))
	{
		fprintf(f, "[reader]\nlabel = %s\nprotocol = internal\ndetect = CD\ndevice = %s\n" READER_DEFAULTS, name, path);
		count++;
	}
	return count;
}

/* usb-FTDI_...: Easymouse and other mouse compatible readers with an FTDI chip */
static void add_easymouse(FILE *f, const char *name, int32_t nr)
{
	fprintf(f, "[reader]\nlabel = easymouse_%02d\nprotocol = mouse\ndetect = CD\ndevice = " SERIAL_DIR "/%s\n" READER_DEFAULTS, nr, name);
}

/* usb-Argolis_<model>_<serial>-if<interface>-port0: Smargo readers */
static int32_t add_smargo(FILE *f, const char *name, int32_t *single, int32_t *triple)
{
	const char *serial = strrchr(name, '_');
	const char *iface = serial ? strstr(serial, "-if") : NULL;
	if(!iface || iface == ++serial)
		{ return 0; }

	int32_t len = iface - serial;
	if(strstr(name, "Triple"))
	{
		// every slot of a Triple Reader+ is an interface of its own
		fprintf(f, "[reader]\nlabel = Smargo_TP%d\nprotocol = smartreader\ndevice = TripleP%d;Serial:%.*s\ndetect = CD\n" READER_DEFAULTS,
			++*triple, atoi(iface + 3) + 1, len, serial);
	}
	else
	{
		fprintf(f, "[reader]\nlabel = Smargo_%d\nprotocol = smartreader\ndevice = Serial:%.*s\ndetect = CD\n" READER_DEFAULTS,
			++*single, len, serial);
	}
	return 1;
}

static int32_t add_usb(FILE *f)
{
	struct dirent **list = NULL;
	int32_t i, count = 0, easymouse = 0, single = 0, triple = 0;
	int32_t n = scandir(SERIAL_DIR, &list, 0, alphasort);
	for(i = 0; i < n; i++)
	{
		const char *name = list[i]->d_name;
		if(!strncmp(name, "usb-FTDI_", 9))
		{
			add_easymouse(f, name, ++easymouse);
			count++;
		}
		else if(!strncmp(name, "usb-Argolis_", 12))
			{ count += add_smargo(f, name, &single, &triple); }
		free(list[i]);
	}
	free(list);
	return count;
}

#ifdef CARDREADER_PCSC
static int32_t add_pcsc(FILE *f)
{
	int32_t count = 0;
	char *names = pcsc_reader_names(), *name;
	for(name = names; name && *name; name += cs_strlen(name) + 1)
	{
		fprintf(f, "[reader]\nlabel = pcsc_%02d\ndescription = %s\nprotocol = pcsc\ndevice = %d\n" READER_DEFAULTS, count + 1, name, count);
		count++;
	}
	NULLFREE(names);
	return count;
}
#endif

FILE *conf_file(const char *filename)
{
	int32_t count = 0;
	FILE *f = tmpfile();
	if(!f)
		{ return NULL; }

	if(!strcmp(filename, "oscam.user"))
	{
		fprintf(f, "[account]\nuser = dvbapi\nau = 1\ngroup = 1\n\n");
		count++;
	}
	else if(!strcmp(filename, "oscam.server"))
	{
		count += add_internal(f, "sci0");
		count += add_internal(f, "sci1");
		count += add_usb(f);
#ifdef CARDREADER_PCSC
		count += add_pcsc(f);
#endif
		if(count)
			{ cs_log("no %s, using %d card reader(s) found on this system", filename, count); }
	}

	if(!count)
	{
		fclose(f);
		return NULL;
	}
	rewind(f);
	return f;
}

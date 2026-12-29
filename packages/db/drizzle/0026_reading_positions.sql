CREATE TABLE "reader_logins" (
	"user_id" text PRIMARY KEY NOT NULL,
	"key_hash" text NOT NULL,
	"last_used_at" timestamp with time zone,
	"created_at" timestamp with time zone DEFAULT now() NOT NULL
);
--> statement-breakpoint
CREATE TABLE "reading_positions" (
	"user_id" text NOT NULL,
	"book_key" text NOT NULL,
	"position" text NOT NULL,
	"progress" real NOT NULL,
	"device" text NOT NULL,
	"device_id" text,
	"read_at" timestamp with time zone NOT NULL,
	CONSTRAINT "reading_positions_user_id_book_key_pk" PRIMARY KEY("user_id","book_key")
);
--> statement-breakpoint
ALTER TABLE "sent_books" ADD COLUMN "book_key" text;--> statement-breakpoint
ALTER TABLE "reader_logins" ADD CONSTRAINT "reader_logins_user_id_user_id_fk" FOREIGN KEY ("user_id") REFERENCES "public"."user"("id") ON DELETE cascade ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "reading_positions" ADD CONSTRAINT "reading_positions_user_id_user_id_fk" FOREIGN KEY ("user_id") REFERENCES "public"."user"("id") ON DELETE cascade ON UPDATE no action;